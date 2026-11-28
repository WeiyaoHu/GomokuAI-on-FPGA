-- BoardEncoder.vhd
-- Decodes the 450-bit board_in (225 cells * 2 bits) into 3 feature-map
-- channels stored in an external BRAM:
--   channel 0 (own)   at addresses   0 .. 224
--   channel 1 (opp)   at addresses 225 .. 449
--   channel 2 (empty) at addresses 450 .. 674
-- Each cell encoding:
--   "00" empty   -> own=0,  opp=0,  empty=127
--   "01" own     -> own=127,opp=0,  empty=0
--   "10" opp     -> own=0,  opp=127,empty=0
--   "11" unused
-- INT8 value 127 corresponds to the Python input_scale = 1/127 convention
-- (i.e. a boolean "is this cell type X" feature scaled to fill the INT8 range).
--
-- Total run time: 675 writes -> 675 cycles + a few setup cycles.

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity BoardEncoder is
    Port (
        clk        : in  STD_LOGIC;
        rst        : in  STD_LOGIC;
        start      : in  STD_LOGIC;
        board_in   : in  STD_LOGIC_VECTOR(449 downto 0);
        -- BRAM write port (one byte per cycle)
        wr_en      : out STD_LOGIC;
        wr_addr    : out STD_LOGIC_VECTOR(9 downto 0);   -- 0..674
        wr_data    : out STD_LOGIC_VECTOR(7 downto 0);   -- INT8
        done       : out STD_LOGIC
    );
end BoardEncoder;

architecture Behavioral of BoardEncoder is
    type state_type is (S_IDLE, S_WRITE, S_DONE);
    signal state    : state_type := S_IDLE;

    signal ch_cnt   : unsigned(1 downto 0) := (others => '0');   -- 0..2
    signal pos_cnt  : unsigned(7 downto 0) := (others => '0');   -- 0..224

    constant V_HI : std_logic_vector(7 downto 0) := x"7F";       -- 127
    constant V_LO : std_logic_vector(7 downto 0) := x"00";       -- 0
begin

    process(clk, rst)
        variable bit_hi : std_logic;
        variable bit_lo : std_logic;
        variable cell   : std_logic_vector(1 downto 0);
        variable addr_v : unsigned(9 downto 0);
    begin
        if rst = '1' then
            state   <= S_IDLE;
            ch_cnt  <= (others => '0');
            pos_cnt <= (others => '0');
            wr_en   <= '0';
            wr_addr <= (others => '0');
            wr_data <= (others => '0');
            done    <= '0';

        elsif rising_edge(clk) then
            wr_en <= '0';
            done  <= '0';

            case state is
                when S_IDLE =>
                    if start = '1' then
                        ch_cnt  <= (others => '0');
                        pos_cnt <= (others => '0');
                        state   <= S_WRITE;
                    end if;

                when S_WRITE =>
                    -- Extract the 2-bit cell at index pos_cnt from board_in.
                    bit_hi := board_in(to_integer(pos_cnt) * 2 + 1);
                    bit_lo := board_in(to_integer(pos_cnt) * 2);
                    cell   := bit_hi & bit_lo;

                    -- Pick HI or LO based on (channel, cell type).
                    case ch_cnt is
                        when "00" =>     -- own channel: HI iff cell="01"
                            if cell = "01" then wr_data <= V_HI; else wr_data <= V_LO; end if;
                        when "01" =>     -- opp channel: HI iff cell="10"
                            if cell = "10" then wr_data <= V_HI; else wr_data <= V_LO; end if;
                        when others =>   -- empty channel: HI iff cell="00"
                            if cell = "00" then wr_data <= V_HI; else wr_data <= V_LO; end if;
                    end case;

                    -- addr = ch*225 + pos
                    -- NOTE: do this via integer arithmetic.  Using "ch_cnt * 225"
                    -- in numeric_std truncates 225 to L'length=2 bits (= 1) and
                    -- silently maps all three channels to overlapping addresses.
                    addr_v  := to_unsigned(to_integer(ch_cnt) * 225 +
                                           to_integer(pos_cnt), 10);
                    wr_addr <= std_logic_vector(addr_v);
                    wr_en   <= '1';

                    -- Advance counters
                    if pos_cnt = to_unsigned(224, 8) then
                        pos_cnt <= (others => '0');
                        if ch_cnt = "10" then
                            state <= S_DONE;
                        else
                            ch_cnt <= ch_cnt + 1;
                        end if;
                    else
                        pos_cnt <= pos_cnt + 1;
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
