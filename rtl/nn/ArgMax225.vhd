-- ArgMax225.vhd
-- Finds the index (0..224) of the maximum signed-8-bit score among 225 values.
-- Scores are read serially from an external BRAM (1-cycle read latency):
--   - On start='1' pulse, FSM walks addresses 0..224 and tracks running best.
--   - After all 225 scanned, asserts done='1' for one cycle.

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity ArgMax225 is
    Port (
        clk        : in  STD_LOGIC;
        rst        : in  STD_LOGIC;
        start      : in  STD_LOGIC;                        -- 1-cycle pulse to begin
        score_in   : in  STD_LOGIC_VECTOR(7 downto 0);    -- INT8 score from BRAM
        addr_out   : out STD_LOGIC_VECTOR(7 downto 0);    -- 0..224 presented to BRAM
        done       : out STD_LOGIC;                        -- 1-cycle pulse when finished
        best_idx   : out STD_LOGIC_VECTOR(7 downto 0)     -- 0..224 argmax index
    );
end ArgMax225;

architecture Behavioral of ArgMax225 is
    type state_type is (S_IDLE, S_FETCH, S_DONE);
    signal state    : state_type := S_IDLE;

    signal addr_cnt : unsigned(7 downto 0) := (others => '0');
    signal best_v   : signed(7 downto 0)   := to_signed(-128, 8);
    signal best_i   : unsigned(7 downto 0) := (others => '0');

    -- BRAM read latency = 1 cycle, so when score_in arrives it
    -- corresponds to the address presented one cycle earlier (addr_d).
    signal addr_d   : unsigned(7 downto 0) := (others => '0');
    signal fetch_d  : std_logic := '0';
begin

    addr_out <= std_logic_vector(addr_cnt);

    process(clk, rst)
    begin
        if rst = '1' then
            state    <= S_IDLE;
            addr_cnt <= (others => '0');
            best_v   <= to_signed(-128, 8);
            best_i   <= (others => '0');
            addr_d   <= (others => '0');
            fetch_d  <= '0';
            done     <= '0';
            best_idx <= (others => '0');

        elsif rising_edge(clk) then
            done    <= '0';
            addr_d  <= addr_cnt;
            fetch_d <= '0';

            case state is
                when S_IDLE =>
                    if start = '1' then
                        addr_cnt <= (others => '0');
                        best_v   <= to_signed(-128, 8);
                        best_i   <= (others => '0');
                        state    <= S_FETCH;
                    end if;

                when S_FETCH =>
                    if addr_cnt < to_unsigned(224, 8) then
                        addr_cnt <= addr_cnt + 1;
                    end if;
                    fetch_d <= '1';

                    -- Compare the score that just arrived for addr_d
                    if fetch_d = '1' then
                        if signed(score_in) > best_v then
                            best_v <= signed(score_in);
                            best_i <= addr_d;
                        end if;
                        if addr_d = to_unsigned(224, 8) then
                            state <= S_DONE;
                        end if;
                    end if;

                when S_DONE =>
                    best_idx <= std_logic_vector(best_i);
                    done     <= '1';
                    state    <= S_IDLE;

                when others =>
                    state <= S_IDLE;
            end case;
        end if;
    end process;

end Behavioral;
