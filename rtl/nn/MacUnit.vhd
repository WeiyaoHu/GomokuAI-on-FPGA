-- MacUnit.vhd
-- One INT8 x INT8 multiply with INT32 accumulation.
-- Synchronous priority (highest first):
--   rst        -> acc <= 0
--   load='1'   -> acc <= signed(acc_init)         (e.g. preload with bias)
--   clr ='1'   -> acc <= 0
--   en  ='1'   -> acc <= acc + signed(a_in) * signed(b_in)
-- Vivado implements this multiply in LUTs (no DSP48 inferred).

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity MacUnit is
    Port (
        clk      : in  STD_LOGIC;
        rst      : in  STD_LOGIC;
        clr      : in  STD_LOGIC;                          -- sync clear of accumulator
        load     : in  STD_LOGIC;                          -- preload acc with acc_init
        en       : in  STD_LOGIC;                          -- accumulate this cycle
        a_in     : in  STD_LOGIC_VECTOR(7 downto 0);      -- INT8 operand A (activation)
        b_in     : in  STD_LOGIC_VECTOR(7 downto 0);      -- INT8 operand B (weight)
        acc_init : in  STD_LOGIC_VECTOR(31 downto 0);     -- INT32 preload (bias)
        acc_out  : out STD_LOGIC_VECTOR(31 downto 0)      -- INT32 accumulator
    );
end MacUnit;

architecture Behavioral of MacUnit is
    signal acc     : signed(31 downto 0) := (others => '0');
    signal product : signed(15 downto 0);
begin

    product <= signed(a_in) * signed(b_in);

    process(clk, rst)
    begin
        if rst = '1' then
            acc <= (others => '0');
        elsif rising_edge(clk) then
            if load = '1' then
                acc <= signed(acc_init);
            elsif clr = '1' then
                acc <= (others => '0');
            elsif en = '1' then
                acc <= acc + resize(product, 32);
            end if;
        end if;
    end process;

    acc_out <= std_logic_vector(acc);

end Behavioral;
