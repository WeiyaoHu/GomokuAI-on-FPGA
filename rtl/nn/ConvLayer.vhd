-- ConvLayer.vhd
-- Generic INT8 2D convolution layer with zero-padding, ReLU and requantization.
-- One layer instance has its own private weight ROM, bias ROM, MAC unit
-- and Requant unit.  Computation is strictly sequential, one output pixel
-- per output channel at a time.
--
-- Address pipeline:
--   cycle N   : counters (ic,ky,kx) -> addr presented to weight ROM + input BRAM
--   cycle N+1 : BRAM/ROM return data; MAC fires (en=1)
-- So one MAC step = one cycle, after a 1-cycle warm-up.  Total MAC time per
-- output pixel = T + 1 cycles where T = IN_CH * K * K.
--
-- Per (out_y, out_x, oc) sequence:
--   S_LOAD_BIAS  : 1 cycle  (bias ROM addr presented)
--   S_WAIT_BIAS  : 1 cycle  (bias data valid, load it into MAC accumulator)
--   S_PIPE       : T cycles (present addr + fire MAC)
--   S_DRAIN      : 1 cycle  (let the last MAC settle into acc)
--   S_REQ_WAIT   : 2 cycles (Requant pipeline)
--   S_WRITE      : 1 cycle  (commit one INT8 byte to output BRAM)
-- Total per output point = T + 6 cycles.
--
-- For the policy layer (K=1, OUT_CH=1) the same FSM works with K=1, PAD=0.

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity ConvLayer is
    Generic (
        IN_CH         : integer := 16;
        OUT_CH        : integer := 16;
        K             : integer := 3;        -- 1 or 3
        PAD           : integer := 1;        -- 0 for 1x1, 1 for 3x3
        WEIGHTS_FILE  : string  := "";
        BIAS_FILE     : string  := "";
        M_INT         : integer := 0;        -- requantization multiplier
        SHIFT_BITS    : integer := 24;
        USE_RELU      : boolean := true
    );
    Port (
        clk            : in  STD_LOGIC;
        rst            : in  STD_LOGIC;
        start          : in  STD_LOGIC;
        done           : out STD_LOGIC;

        -- Input feature-map BRAM (read port)
        in_bram_addr   : out STD_LOGIC_VECTOR(11 downto 0);
        in_bram_data   : in  STD_LOGIC_VECTOR(7 downto 0);

        -- Output feature-map BRAM (write port)
        out_bram_addr  : out STD_LOGIC_VECTOR(11 downto 0);
        out_bram_data  : out STD_LOGIC_VECTOR(7 downto 0);
        out_bram_we    : out STD_LOGIC
    );
end ConvLayer;

architecture Behavioral of ConvLayer is
    constant T          : integer := IN_CH * K * K;
    constant W_DEPTH    : integer := IN_CH * OUT_CH * K * K;
    constant W_ADDR_W   : integer := 14;     -- supports up to 16k weights
    constant B_ADDR_W   : integer := 4;      -- OUT_CH up to 16

    type state_type is (S_IDLE, S_LOAD_BIAS, S_WAIT_BIAS,
                        S_PIPE, S_DRAIN, S_REQ_WAIT, S_WRITE,
                        S_NEXT, S_DONE);
    signal state : state_type := S_IDLE;

    -- Output position + channel counters
    signal out_y  : unsigned(3 downto 0) := (others => '0');   -- 0..14
    signal out_x  : unsigned(3 downto 0) := (others => '0');
    signal oc_cnt : unsigned(B_ADDR_W-1 downto 0) := (others => '0');

    -- MAC-step counters (inner loop): ic, ky, kx
    signal ic_cnt : unsigned(7 downto 0) := (others => '0');
    signal ky_cnt : unsigned(1 downto 0) := (others => '0');
    signal kx_cnt : unsigned(1 downto 0) := (others => '0');
    signal fetch_cnt : unsigned(8 downto 0) := (others => '0');  -- 0..T

    -- ROM signals
    signal w_addr : std_logic_vector(W_ADDR_W-1 downto 0) := (others => '0');
    signal w_data : std_logic_vector(7 downto 0);
    signal b_addr : std_logic_vector(B_ADDR_W-1 downto 0) := (others => '0');
    signal b_data : std_logic_vector(31 downto 0);

    -- MAC + Requant signals
    signal mac_clr  : std_logic := '0';
    signal mac_load : std_logic := '0';
    signal mac_en   : std_logic := '0';
    signal mac_a    : std_logic_vector(7 downto 0);
    signal mac_acc  : std_logic_vector(31 downto 0);

    signal rq_en    : std_logic := '0';
    signal rq_valid : std_logic;
    signal rq_out   : std_logic_vector(7 downto 0);

    -- 1-cycle delayed "padding" flag (matches BRAM read latency).
    signal padding_d : std_logic := '0';

begin

    --------------------------------------------------------------------------
    -- ROMs
    --------------------------------------------------------------------------
    u_w_rom : entity work.WeightsRom
        generic map (
            FILENAME => WEIGHTS_FILE,
            N_WORDS  => W_DEPTH,
            DATA_W   => 8,
            ADDR_W   => W_ADDR_W
        )
        port map (
            clk  => clk,
            addr => w_addr,
            data => w_data
        );

    u_b_rom : entity work.WeightsRom
        generic map (
            FILENAME => BIAS_FILE,
            N_WORDS  => OUT_CH,
            DATA_W   => 32,
            ADDR_W   => B_ADDR_W
        )
        port map (
            clk  => clk,
            addr => b_addr,
            data => b_data
        );

    --------------------------------------------------------------------------
    -- MAC + Requant
    --------------------------------------------------------------------------
    u_mac : entity work.MacUnit
        port map (
            clk      => clk,
            rst      => rst,
            clr      => mac_clr,
            load     => mac_load,
            en       => mac_en,
            a_in     => mac_a,
            b_in     => w_data,
            acc_init => b_data,
            acc_out  => mac_acc
        );

    u_rq : entity work.Requant
        generic map (
            M_INT      => M_INT,
            SHIFT_BITS => SHIFT_BITS,
            USE_RELU   => USE_RELU
        )
        port map (
            clk    => clk,
            rst    => rst,
            en     => rq_en,
            acc_in => mac_acc,
            valid  => rq_valid,
            out_q  => rq_out
        );

    --------------------------------------------------------------------------
    -- Combinational addressing
    --   Input BRAM address  = ic * 225 + in_y * 15 + in_x
    --   in_y = out_y + ky - PAD, in_x = out_x + kx - PAD
    --   When (in_y, in_x) is outside [0,14] -> zero-pad (mac_a = 0)
    --------------------------------------------------------------------------
    process(ic_cnt, ky_cnt, kx_cnt, out_y, out_x)
        variable in_y_v : integer;
        variable in_x_v : integer;
        variable addr_v : integer;
    begin
        in_y_v := to_integer(out_y) + to_integer(ky_cnt) - PAD;
        in_x_v := to_integer(out_x) + to_integer(kx_cnt) - PAD;
        if in_y_v < 0 or in_y_v > 14 or in_x_v < 0 or in_x_v > 14 then
            addr_v := 0;                  -- bogus addr, data will be masked
        else
            addr_v := to_integer(ic_cnt) * 225 + in_y_v * 15 + in_x_v;
        end if;
        in_bram_addr <= std_logic_vector(to_unsigned(addr_v, 12));
    end process;

    -- mac_a = bram_data, unless previous cycle's address was a padding slot
    mac_a <= (others => '0') when padding_d = '1' else in_bram_data;

    -- Weight ROM address (oc * IN_CH*K*K + step)
    process(oc_cnt, ic_cnt, ky_cnt, kx_cnt)
        variable step_v : integer;
        variable addr_v : integer;
    begin
        step_v := to_integer(ic_cnt) * K * K
                  + to_integer(ky_cnt) * K
                  + to_integer(kx_cnt);
        addr_v := to_integer(oc_cnt) * (IN_CH * K * K) + step_v;
        w_addr <= std_logic_vector(to_unsigned(addr_v, W_ADDR_W));
    end process;

    -- Output BRAM write side
    out_bram_data <= rq_out;
    process(oc_cnt, out_y, out_x)
        variable addr_v : integer;
    begin
        addr_v := to_integer(oc_cnt) * 225 + to_integer(out_y) * 15 + to_integer(out_x);
        out_bram_addr <= std_logic_vector(to_unsigned(addr_v, 12));
    end process;

    -- Bias ROM address
    b_addr <= std_logic_vector(oc_cnt);

    --------------------------------------------------------------------------
    -- Main FSM
    --------------------------------------------------------------------------
    process(clk, rst)
        variable in_y_v : integer;
        variable in_x_v : integer;
    begin
        if rst = '1' then
            state          <= S_IDLE;
            out_y          <= (others => '0');
            out_x          <= (others => '0');
            oc_cnt         <= (others => '0');
            ic_cnt         <= (others => '0');
            ky_cnt         <= (others => '0');
            kx_cnt         <= (others => '0');
            fetch_cnt      <= (others => '0');
            padding_d      <= '0';
            mac_clr        <= '0';
            mac_load       <= '0';
            mac_en         <= '0';
            rq_en          <= '0';
            out_bram_we    <= '0';
            done           <= '0';

        elsif rising_edge(clk) then
            -- Default one-cycle pulses
            mac_clr     <= '0';
            mac_load    <= '0';
            mac_en      <= '0';
            rq_en       <= '0';
            out_bram_we <= '0';
            done        <= '0';
            padding_d   <= '0';

            case state is
                when S_IDLE =>
                    if start = '1' then
                        out_y  <= (others => '0');
                        out_x  <= (others => '0');
                        oc_cnt <= (others => '0');
                        state  <= S_LOAD_BIAS;
                    end if;

                when S_LOAD_BIAS =>
                    -- bias ROM addr is on bus (combinational); 1 cycle latency.
                    state <= S_WAIT_BIAS;

                when S_WAIT_BIAS =>
                    -- bias data is valid this cycle; pulse load on MAC so that
                    -- next cycle acc <= bias.
                    mac_load  <= '1';
                    ic_cnt    <= (others => '0');
                    ky_cnt    <= (others => '0');
                    kx_cnt    <= (others => '0');
                    fetch_cnt <= (others => '0');
                    state     <= S_PIPE;

                when S_PIPE =>
                    -- If we still have addresses to present, do so and arm MAC
                    -- for next cycle.
                    if fetch_cnt < to_unsigned(T, 9) then
                        mac_en <= '1';

                        -- Compute padding flag for the address presented THIS cycle.
                        in_y_v := to_integer(out_y) + to_integer(ky_cnt) - PAD;
                        in_x_v := to_integer(out_x) + to_integer(kx_cnt) - PAD;
                        if in_y_v < 0 or in_y_v > 14 or
                           in_x_v < 0 or in_x_v > 14 then
                            padding_d <= '1';
                        else
                            padding_d <= '0';
                        end if;

                        fetch_cnt <= fetch_cnt + 1;

                        -- Only advance (ic, ky, kx) when there is still a NEXT step
                        -- to present.  On the final step we leave the counters as
                        -- they are so the combinational w_addr / in_bram_addr stay
                        -- inside the valid range during S_DRAIN.
                        if fetch_cnt < to_unsigned(T-1, 9) then
                            if kx_cnt = to_unsigned(K-1, 2) then
                                kx_cnt <= (others => '0');
                                if ky_cnt = to_unsigned(K-1, 2) then
                                    ky_cnt <= (others => '0');
                                    ic_cnt <= ic_cnt + 1;
                                else
                                    ky_cnt <= ky_cnt + 1;
                                end if;
                            else
                                kx_cnt <= kx_cnt + 1;
                            end if;
                        end if;
                    else
                        -- All T fetches done; the last MAC fires this cycle.
                        state <= S_DRAIN;
                    end if;

                when S_DRAIN =>
                    -- One cycle to let the final MAC's acc latch.
                    rq_en <= '1';
                    state <= S_REQ_WAIT;

                when S_REQ_WAIT =>
                    if rq_valid = '1' then
                        state <= S_WRITE;
                    end if;

                when S_WRITE =>
                    out_bram_we <= '1';
                    state       <= S_NEXT;

                when S_NEXT =>
                    -- Advance oc, then out_x, then out_y
                    if oc_cnt = to_unsigned(OUT_CH-1, B_ADDR_W) then
                        oc_cnt <= (others => '0');
                        if out_x = to_unsigned(14, 4) then
                            out_x <= (others => '0');
                            if out_y = to_unsigned(14, 4) then
                                state <= S_DONE;
                            else
                                out_y <= out_y + 1;
                                state <= S_LOAD_BIAS;
                            end if;
                        else
                            out_x <= out_x + 1;
                            state <= S_LOAD_BIAS;
                        end if;
                    else
                        oc_cnt <= oc_cnt + 1;
                        state  <= S_LOAD_BIAS;
                    end if;

                when S_DONE =>
                    done  <= '1';
                    state <= S_IDLE;

                when others =>
                    state <= S_IDLE;
            end case;
        end if;
    end process;

end Behavioral;
