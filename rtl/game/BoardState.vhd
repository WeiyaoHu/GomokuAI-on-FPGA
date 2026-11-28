library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity BoardState is
    Port (
        clk         : in  STD_LOGIC;
        rst         : in  STD_LOGIC;
        clear       : in  STD_LOGIC;
        place_en    : in  STD_LOGIC;
        place_idx   : in  STD_LOGIC_VECTOR(7 downto 0);
        place_value : in  STD_LOGIC_VECTOR(1 downto 0);
        cell_idx    : in  STD_LOGIC_VECTOR(7 downto 0);
        cell_value  : out STD_LOGIC_VECTOR(1 downto 0);
        board_flat  : out STD_LOGIC_VECTOR(449 downto 0)
    );
end BoardState;

architecture Behavioral of BoardState is
    type board_t is array (0 to 224) of STD_LOGIC_VECTOR(1 downto 0);
    signal board_mem : board_t := (others => "00");
begin

    process(clk, rst)
        variable idx_v : integer;
    begin
        if rst = '1' then
            board_mem <= (others => "00");
        elsif rising_edge(clk) then
            if clear = '1' then
                board_mem <= (others => "00");
            elsif place_en = '1' then
                idx_v := to_integer(unsigned(place_idx));
                if idx_v >= 0 and idx_v <= 224 then
                    board_mem(idx_v) <= place_value;
                end if;
            end if;
        end if;
    end process;

    cell_value <= board_mem(to_integer(unsigned(cell_idx)))
        when unsigned(cell_idx) <= to_unsigned(224, 8) else "11";

    process(board_mem)
        variable flat_v : STD_LOGIC_VECTOR(449 downto 0);
    begin
        flat_v := (others => '0');
        for idx in 0 to 224 loop
            flat_v(2 * idx + 1 downto 2 * idx) := board_mem(idx);
        end loop;
        board_flat <= flat_v;
    end process;

end Behavioral;