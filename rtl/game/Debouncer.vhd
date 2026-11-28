library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity Debouncer is
    generic (
        CLK_FREQ_HZ : integer := 100_000_000;
        DEBOUNCE_MS : integer := 10
    );
    port (
        clk    : in  STD_LOGIC;
        rst    : in  STD_LOGIC;
        btn_in : in  STD_LOGIC;
        level  : out STD_LOGIC;
        pulse  : out STD_LOGIC
    );
end Debouncer;

architecture Behavioral of Debouncer is
    constant CNT_MAX : integer := (CLK_FREQ_HZ / 1000) * DEBOUNCE_MS;

    signal sync_r    : STD_LOGIC_VECTOR(1 downto 0) := (others => '0');
    signal cnt_r     : unsigned(31 downto 0)        := (others => '0');
    signal stable_r  : STD_LOGIC                    := '0';
    signal stable_d  : STD_LOGIC                    := '0';
begin

    process(clk)
    begin
        if rising_edge(clk) then
            sync_r <= sync_r(0) & btn_in;
        end if;
    end process;

    process(clk, rst)
    begin
        if rst = '1' then
            cnt_r    <= (others => '0');
            stable_r <= '0';
            stable_d <= '0';
        elsif rising_edge(clk) then
            if sync_r(1) /= stable_r then
                if cnt_r >= to_unsigned(CNT_MAX, cnt_r'length) then
                    stable_r <= sync_r(1);
                    cnt_r    <= (others => '0');
                else
                    cnt_r <= cnt_r + 1;
                end if;
            else
                cnt_r <= (others => '0');
            end if;

            stable_d <= stable_r;
        end if;
    end process;

    level <= stable_r;
    pulse <= '1' when (stable_r = '1' and stable_d = '0') else '0';

end Behavioral;
