-- NnTop.vhd
-- Top-level neural-network inference accelerator.
-- Black-box contract (see entity port comments below):
--   board_in -> (BoardEncoder) -> bram_a
--   bram_a   -> (conv1)        -> bram_b
--   bram_b   -> (conv2)        -> bram_a
--   bram_a   -> (conv3)        -> bram_b
--   bram_b   -> (policy 1x1)   -> bram_out (225 scores, INT8)
--   bram_out -> (ArgMax225)    -> best_idx
--
-- Pipeline is strictly sequential; only one sub-module is active at a time.
-- ~1.24M cycles per inference (~24.8 ms at 50 MHz).

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity NnTop is
    Generic (
        -- Per-layer requantization multipliers (round(M * 2^SHIFT_BITS)).
        -- Defaults match the meta from train_gomoku_cnn.ipynb run on 2024 data.
        SHIFT_BITS     : integer := 24;
        M_INT_CONV1    : integer := 75906;
        M_INT_CONV2    : integer := 44381;
        M_INT_CONV3    : integer := 28522;
        M_INT_POLICY   : integer := 659760;

        -- Absolute path to the weights/ directory (must end with '/').
        WEIGHTS_PATH   : string  := "D:/DSS/Final_Project/weights/"
    );
    Port (
        clk        : in  STD_LOGIC;
        rst        : in  STD_LOGIC;

        -- Game-side interface
        start          : in  STD_LOGIC;                         -- pulse 1 cycle to begin
        board_in       : in  STD_LOGIC_VECTOR(449 downto 0);    -- 225 cells * 2 bits, ABSOLUTE
                                                                 -- "00"=empty, "01"=black, "10"=white
        current_player : in  STD_LOGIC;                         -- '0' = black to move
                                                                 -- '1' = white to move
        done           : out STD_LOGIC;                          -- held high after inference
        best_idx       : out STD_LOGIC_VECTOR(7 downto 0)       -- 0..224, argmax move
    );
end NnTop;

architecture Structural of NnTop is
    --------------------------------------------------------------------------
    -- Local BRAMs (inferred from signal arrays + ram_style attribute)
    --------------------------------------------------------------------------
    type bram_mid_t  is array (0 to 3599) of std_logic_vector(7 downto 0);  -- 16ch * 225
    type bram_out_t  is array (0 to 224)  of std_logic_vector(7 downto 0);  --  1ch * 225

    signal bram_a   : bram_mid_t := (others => (others => '0'));
    signal bram_b   : bram_mid_t := (others => (others => '0'));
    signal bram_o   : bram_out_t := (others => (others => '0'));

    attribute ram_style : string;
    attribute ram_style of bram_a : signal is "block";
    attribute ram_style of bram_b : signal is "block";
    attribute ram_style of bram_o : signal is "block";

    -- bram_a port signals
    signal a_rd_addr : std_logic_vector(11 downto 0) := (others => '0');
    signal a_rd_data : std_logic_vector(7 downto 0);
    signal a_wr_addr : std_logic_vector(11 downto 0) := (others => '0');
    signal a_wr_data : std_logic_vector(7 downto 0) := (others => '0');
    signal a_we      : std_logic := '0';

    -- bram_b port signals
    signal b_rd_addr : std_logic_vector(11 downto 0) := (others => '0');
    signal b_rd_data : std_logic_vector(7 downto 0);
    signal b_wr_addr : std_logic_vector(11 downto 0) := (others => '0');
    signal b_wr_data : std_logic_vector(7 downto 0) := (others => '0');
    signal b_we      : std_logic := '0';

    -- bram_o port signals
    signal o_rd_addr : std_logic_vector(7 downto 0) := (others => '0');
    signal o_rd_data : std_logic_vector(7 downto 0);
    signal o_wr_addr : std_logic_vector(11 downto 0) := (others => '0');
    signal o_wr_data : std_logic_vector(7 downto 0) := (others => '0');
    signal o_we      : std_logic := '0';

    --------------------------------------------------------------------------
    -- Per-sub-module signals
    --------------------------------------------------------------------------
    -- BoardEncoder
    signal enc_start    : std_logic := '0';
    signal enc_wr_en    : std_logic;
    signal enc_wr_addr  : std_logic_vector(9 downto 0);
    signal enc_wr_data  : std_logic_vector(7 downto 0);
    signal enc_done     : std_logic;

    -- ConvLayer 1
    signal c1_start, c1_done : std_logic := '0';
    signal c1_in_addr        : std_logic_vector(11 downto 0);
    signal c1_in_data        : std_logic_vector(7 downto 0);
    signal c1_out_addr       : std_logic_vector(11 downto 0);
    signal c1_out_data       : std_logic_vector(7 downto 0);
    signal c1_we             : std_logic;

    -- ConvLayer 2
    signal c2_start, c2_done : std_logic := '0';
    signal c2_in_addr        : std_logic_vector(11 downto 0);
    signal c2_in_data        : std_logic_vector(7 downto 0);
    signal c2_out_addr       : std_logic_vector(11 downto 0);
    signal c2_out_data       : std_logic_vector(7 downto 0);
    signal c2_we             : std_logic;

    -- ConvLayer 3
    signal c3_start, c3_done : std_logic := '0';
    signal c3_in_addr        : std_logic_vector(11 downto 0);
    signal c3_in_data        : std_logic_vector(7 downto 0);
    signal c3_out_addr       : std_logic_vector(11 downto 0);
    signal c3_out_data       : std_logic_vector(7 downto 0);
    signal c3_we             : std_logic;

    -- Policy (1x1 conv)
    signal cp_start, cp_done : std_logic := '0';
    signal cp_in_addr        : std_logic_vector(11 downto 0);
    signal cp_in_data        : std_logic_vector(7 downto 0);
    signal cp_out_addr       : std_logic_vector(11 downto 0);
    signal cp_out_data       : std_logic_vector(7 downto 0);
    signal cp_we             : std_logic;

    -- ArgMax225
    signal am_start    : std_logic := '0';
    signal am_score_in : std_logic_vector(7 downto 0);
    signal am_addr_out : std_logic_vector(7 downto 0);
    signal am_done     : std_logic;
    signal am_best_idx : std_logic_vector(7 downto 0);

    --------------------------------------------------------------------------
    -- Top FSM
    --------------------------------------------------------------------------
    type state_type is (
        S_IDLE, S_ENCODE, S_CONV1, S_CONV2, S_CONV3,
        S_POLICY, S_ARGMAX, S_DONE
    );
    signal state : state_type := S_IDLE;

    -- Perspective-view board: "01" = side to move, "10" = opponent.
    -- Derived from absolute board_in by swapping the 2 bits of each cell
    -- when it's white's turn ("00" -> "00", "01" <-> "10").
    signal board_perspective : std_logic_vector(449 downto 0);

begin

    --------------------------------------------------------------------------
    -- Absolute -> perspective translation (combinational).
    -- When current_player='1' (white to move), swap each cell's two bits so
    -- that "01" (black) becomes "10" (opp) and "10" (white) becomes "01" (own).
    --------------------------------------------------------------------------
    gen_persp : for i in 0 to 224 generate
        board_perspective(2*i)   <= board_in(2*i)   when current_player = '0' else board_in(2*i+1);
        board_perspective(2*i+1) <= board_in(2*i+1) when current_player = '0' else board_in(2*i);
    end generate;


    --------------------------------------------------------------------------
    -- BRAM port behavior (read 1 cycle latency, sync write)
    --------------------------------------------------------------------------
    process(clk)
    begin
        if rising_edge(clk) then
            -- bram_a
            a_rd_data <= bram_a(to_integer(unsigned(a_rd_addr)));
            if a_we = '1' then
                bram_a(to_integer(unsigned(a_wr_addr))) <= a_wr_data;
            end if;
            -- bram_b
            b_rd_data <= bram_b(to_integer(unsigned(b_rd_addr)));
            if b_we = '1' then
                bram_b(to_integer(unsigned(b_wr_addr))) <= b_wr_data;
            end if;
            -- bram_o
            o_rd_data <= bram_o(to_integer(unsigned(o_rd_addr)));
            if o_we = '1' then
                bram_o(to_integer(unsigned(o_wr_addr(7 downto 0)))) <= o_wr_data;
            end if;
        end if;
    end process;

    --------------------------------------------------------------------------
    -- Sub-module instances
    --------------------------------------------------------------------------
    u_encoder : entity work.BoardEncoder
        port map (
            clk        => clk,
            rst        => rst,
            start      => enc_start,
            board_in   => board_perspective,
            wr_en      => enc_wr_en,
            wr_addr    => enc_wr_addr,
            wr_data    => enc_wr_data,
            done       => enc_done
        );

    u_conv1 : entity work.ConvLayer
        generic map (
            IN_CH        => 3,
            OUT_CH       => 16,
            K            => 3,
            PAD          => 1,
            WEIGHTS_FILE => WEIGHTS_PATH & "gomoku_cnn_conv1_w.mem",
            BIAS_FILE    => WEIGHTS_PATH & "gomoku_cnn_conv1_b.mem",
            M_INT        => M_INT_CONV1,
            SHIFT_BITS   => SHIFT_BITS,
            USE_RELU     => true
        )
        port map (
            clk            => clk,
            rst            => rst,
            start          => c1_start,
            done           => c1_done,
            in_bram_addr   => c1_in_addr,
            in_bram_data   => c1_in_data,
            out_bram_addr  => c1_out_addr,
            out_bram_data  => c1_out_data,
            out_bram_we    => c1_we
        );

    u_conv2 : entity work.ConvLayer
        generic map (
            IN_CH        => 16,
            OUT_CH       => 16,
            K            => 3,
            PAD          => 1,
            WEIGHTS_FILE => WEIGHTS_PATH & "gomoku_cnn_conv2_w.mem",
            BIAS_FILE    => WEIGHTS_PATH & "gomoku_cnn_conv2_b.mem",
            M_INT        => M_INT_CONV2,
            SHIFT_BITS   => SHIFT_BITS,
            USE_RELU     => true
        )
        port map (
            clk            => clk,
            rst            => rst,
            start          => c2_start,
            done           => c2_done,
            in_bram_addr   => c2_in_addr,
            in_bram_data   => c2_in_data,
            out_bram_addr  => c2_out_addr,
            out_bram_data  => c2_out_data,
            out_bram_we    => c2_we
        );

    u_conv3 : entity work.ConvLayer
        generic map (
            IN_CH        => 16,
            OUT_CH       => 16,
            K            => 3,
            PAD          => 1,
            WEIGHTS_FILE => WEIGHTS_PATH & "gomoku_cnn_conv3_w.mem",
            BIAS_FILE    => WEIGHTS_PATH & "gomoku_cnn_conv3_b.mem",
            M_INT        => M_INT_CONV3,
            SHIFT_BITS   => SHIFT_BITS,
            USE_RELU     => true
        )
        port map (
            clk            => clk,
            rst            => rst,
            start          => c3_start,
            done           => c3_done,
            in_bram_addr   => c3_in_addr,
            in_bram_data   => c3_in_data,
            out_bram_addr  => c3_out_addr,
            out_bram_data  => c3_out_data,
            out_bram_we    => c3_we
        );

    u_policy : entity work.ConvLayer
        generic map (
            IN_CH        => 16,
            OUT_CH       => 1,
            K            => 1,
            PAD          => 0,
            WEIGHTS_FILE => WEIGHTS_PATH & "gomoku_cnn_policy_w.mem",
            BIAS_FILE    => WEIGHTS_PATH & "gomoku_cnn_policy_b.mem",
            M_INT        => M_INT_POLICY,
            SHIFT_BITS   => SHIFT_BITS,
            USE_RELU     => false           -- no ReLU on the last layer
        )
        port map (
            clk            => clk,
            rst            => rst,
            start          => cp_start,
            done           => cp_done,
            in_bram_addr   => cp_in_addr,
            in_bram_data   => cp_in_data,
            out_bram_addr  => cp_out_addr,
            out_bram_data  => cp_out_data,
            out_bram_we    => cp_we
        );

    u_argmax : entity work.ArgMax225
        port map (
            clk      => clk,
            rst      => rst,
            start    => am_start,
            score_in => am_score_in,
            addr_out => am_addr_out,
            done     => am_done,
            best_idx => am_best_idx
        );

    --------------------------------------------------------------------------
    -- BRAM port multiplexing: only one sub-module drives each port at a time,
    -- gated by the current top-level FSM state.
    --------------------------------------------------------------------------

    -- bram_a write port:
    --   S_ENCODE -> BoardEncoder writes (3 channels)
    --   S_CONV2  -> conv2 writes (its output goes back into bram_a)
    a_wr_addr <= "00" & enc_wr_addr when state = S_ENCODE else c2_out_addr;
    a_wr_data <= enc_wr_data        when state = S_ENCODE else c2_out_data;
    a_we      <= enc_wr_en          when state = S_ENCODE else
                 c2_we              when state = S_CONV2  else '0';

    -- bram_a read port:
    --   S_CONV1 -> conv1 reads
    --   S_CONV3 -> conv3 reads
    a_rd_addr <= c1_in_addr when state = S_CONV1 else
                 c3_in_addr when state = S_CONV3 else (others => '0');
    c1_in_data <= a_rd_data;
    c3_in_data <= a_rd_data;

    -- bram_b write port:
    --   S_CONV1 -> conv1 writes
    --   S_CONV3 -> conv3 writes
    b_wr_addr <= c1_out_addr when state = S_CONV1 else c3_out_addr;
    b_wr_data <= c1_out_data when state = S_CONV1 else c3_out_data;
    b_we      <= c1_we       when state = S_CONV1 else
                 c3_we       when state = S_CONV3 else '0';

    -- bram_b read port:
    --   S_CONV2  -> conv2 reads
    --   S_POLICY -> policy reads
    b_rd_addr <= c2_in_addr when state = S_CONV2  else
                 cp_in_addr when state = S_POLICY else (others => '0');
    c2_in_data <= b_rd_data;
    cp_in_data <= b_rd_data;

    -- bram_o write port: only policy writes
    o_wr_addr <= cp_out_addr;
    o_wr_data <= cp_out_data;
    o_we      <= cp_we when state = S_POLICY else '0';

    -- bram_o read port: only ArgMax reads
    o_rd_addr <= am_addr_out;
    am_score_in <= o_rd_data;

    --------------------------------------------------------------------------
    -- Top-level FSM
    --------------------------------------------------------------------------
    process(clk, rst)
    begin
        if rst = '1' then
            state     <= S_IDLE;
            enc_start <= '0';
            c1_start  <= '0';
            c2_start  <= '0';
            c3_start  <= '0';
            cp_start  <= '0';
            am_start  <= '0';
            done      <= '0';
            best_idx  <= (others => '0');

        elsif rising_edge(clk) then
            -- one-cycle start pulses
            enc_start <= '0';
            c1_start  <= '0';
            c2_start  <= '0';
            c3_start  <= '0';
            cp_start  <= '0';
            am_start  <= '0';

            case state is
                when S_IDLE =>
                    if start = '1' then
                        enc_start <= '1';
                        state     <= S_ENCODE;
                    end if;

                when S_ENCODE =>
                    if enc_done = '1' then
                        c1_start <= '1';
                        state    <= S_CONV1;
                    end if;

                when S_CONV1 =>
                    if c1_done = '1' then
                        c2_start <= '1';
                        state    <= S_CONV2;
                    end if;

                when S_CONV2 =>
                    if c2_done = '1' then
                        c3_start <= '1';
                        state    <= S_CONV3;
                    end if;

                when S_CONV3 =>
                    if c3_done = '1' then
                        cp_start <= '1';
                        state    <= S_POLICY;
                    end if;

                when S_POLICY =>
                    if cp_done = '1' then
                        am_start <= '1';
                        state    <= S_ARGMAX;
                    end if;

                when S_ARGMAX =>
                    if am_done = '1' then
                        best_idx <= am_best_idx;
                        done     <= '1';
                        state    <= S_DONE;
                    end if;

                when S_DONE =>
                    -- hold done & best_idx until next start
                    if start = '1' then
                        done      <= '0';
                        enc_start <= '1';
                        state     <= S_ENCODE;
                    end if;

                when others =>
                    state <= S_IDLE;
            end case;
        end if;
    end process;

end Structural;
