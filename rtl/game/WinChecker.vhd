library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity WinChecker is
    Port (
        clk      : in  STD_LOGIC;
        board_in : in  STD_LOGIC_VECTOR(449 downto 0);
        last_idx : in  STD_LOGIC_VECTOR(7 downto 0);
        stone    : in  STD_LOGIC_VECTOR(1 downto 0);
        win      : out STD_LOGIC
    );
end WinChecker;

architecture Behavioral of WinChecker is
    function get_cell(
        board_v : STD_LOGIC_VECTOR(449 downto 0);
        row_v   : integer;
        col_v   : integer
    ) return STD_LOGIC_VECTOR is
        variable idx_v : integer;
    begin
        if row_v < 0 or row_v > 14 or col_v < 0 or col_v > 14 then
            return "11";
        end if;
        idx_v := row_v * 15 + col_v;
        return board_v(2 * idx_v + 1 downto 2 * idx_v);
    end function;

    function count4(
        board_v : STD_LOGIC_VECTOR(449 downto 0);
        row_v   : integer;
        col_v   : integer;
        dr      : integer;
        dc      : integer;
        stone_v : STD_LOGIC_VECTOR(1 downto 0)
    ) return integer is
        variable total_v : integer range 0 to 4 := 0;
        variable rr_v    : integer;
        variable cc_v    : integer;
    begin
        for step in 1 to 4 loop
            rr_v := row_v + step * dr;
            cc_v := col_v + step * dc;
            exit when rr_v < 0 or rr_v > 14 or cc_v < 0 or cc_v > 14;
            exit when get_cell(board_v, rr_v, cc_v) /= stone_v;
            total_v := total_v + 1;
        end loop;
        return total_v;
    end function;

    signal win_r : STD_LOGIC := '0';
begin

    process(clk)
        variable idx_v   : integer range 0 to 255;
        variable row_v   : integer range 0 to 14;
        variable col_v   : integer range 0 to 14;
        variable line_h  : integer range 0 to 9;
        variable line_v  : integer range 0 to 9;
        variable line_d1 : integer range 0 to 9;
        variable line_d2 : integer range 0 to 9;
    begin
        if rising_edge(clk) then
            win_r <= '0';
            if (stone = "01" or stone = "10") then
                idx_v := to_integer(unsigned(last_idx));
                if idx_v <= 224 then
                    row_v := idx_v / 15;
                    col_v := idx_v mod 15;

                    line_h  := 1 + count4(board_in, row_v, col_v,  0,  1, stone)
                                 + count4(board_in, row_v, col_v,  0, -1, stone);
                    line_v  := 1 + count4(board_in, row_v, col_v,  1,  0, stone)
                                 + count4(board_in, row_v, col_v, -1,  0, stone);
                    line_d1 := 1 + count4(board_in, row_v, col_v,  1,  1, stone)
                                 + count4(board_in, row_v, col_v, -1, -1, stone);
                    line_d2 := 1 + count4(board_in, row_v, col_v,  1, -1, stone)
                                 + count4(board_in, row_v, col_v, -1,  1, stone);

                    if line_h >= 5 or line_v >= 5 or line_d1 >= 5 or line_d2 >= 5 then
                        win_r <= '1';
                    end if;
                end if;
            end if;
        end if;
    end process;

    win <= win_r;

end Behavioral;
