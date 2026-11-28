-- WeightsRom.vhd
-- Generic single-port synchronous ROM, initialized from a hex .mem file
-- (one value per line, e.g. "F3" for INT8 or "FFFFFDBA" for INT32).
-- The ram_style attribute steers Vivado to map this to a BRAM.

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.TEXTIO.ALL;
use IEEE.STD_LOGIC_TEXTIO.ALL;

entity WeightsRom is
    Generic (
        FILENAME : string  := "";
        N_WORDS  : integer := 16;
        DATA_W   : integer := 8;
        ADDR_W   : integer := 4
    );
    Port (
        clk  : in  STD_LOGIC;
        addr : in  STD_LOGIC_VECTOR(ADDR_W-1 downto 0);
        data : out STD_LOGIC_VECTOR(DATA_W-1 downto 0)
    );
end WeightsRom;

architecture Behavioral of WeightsRom is
    type rom_t is array (0 to N_WORDS-1) of std_logic_vector(DATA_W-1 downto 0);

    impure function init_rom(name : string) return rom_t is
        file     f : text open read_mode is name;
        variable l : line;
        variable v : std_logic_vector(DATA_W-1 downto 0);
        variable r : rom_t := (others => (others => '0'));
    begin
        for i in 0 to N_WORDS-1 loop
            exit when endfile(f);
            readline(f, l);
            hread(l, v);
            r(i) := v;
        end loop;
        return r;
    end function;

    signal rom : rom_t := init_rom(FILENAME);

    attribute ram_style : string;
    attribute ram_style of rom : signal is "block";
begin

    process(clk)
    begin
        if rising_edge(clk) then
            data <= rom(to_integer(unsigned(addr)));
        end if;
    end process;

end Behavioral;
