library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity BoardRenderer is
    Port (
        clk            : in  STD_LOGIC;
        video_on       : in  STD_LOGIC;
        pixel_x        : in  STD_LOGIC_VECTOR(9 downto 0);
        pixel_y        : in  STD_LOGIC_VECTOR(9 downto 0);
        board_in       : in  STD_LOGIC_VECTOR(449 downto 0);
        cursor_row     : in  STD_LOGIC_VECTOR(3 downto 0);
        cursor_col     : in  STD_LOGIC_VECTOR(3 downto 0);
        last_idx       : in  STD_LOGIC_VECTOR(7 downto 0);
        current_player : in  STD_LOGIC;
        ai_busy        : in  STD_LOGIC;
        game_over      : in  STD_LOGIC;
        winner         : in  STD_LOGIC_VECTOR(1 downto 0);
        
        game_state     : in  STD_LOGIC_VECTOR(1 downto 0);
        ai_mode        : in  STD_LOGIC; 
        human_color    : in  STD_LOGIC; -- '0' = human plays black, '1' = human plays white
        
        vga_r          : out STD_LOGIC_VECTOR(3 downto 0);
        vga_g          : out STD_LOGIC_VECTOR(3 downto 0);
        vga_b          : out STD_LOGIC_VECTOR(3 downto 0)
    );
end BoardRenderer;

architecture Behavioral of BoardRenderer is
    constant BOARD_X_OFF : integer := 80;
    constant CELL_SIZE   : integer := 32;
    constant HALF_CELL   : integer := 16;
    constant STONE_R2    : integer := 169;
    constant CURSOR_OUT  : integer := 13;
    constant CURSOR_IN   : integer := 10;
    constant LAST_R2     : integer := 9;

    signal s1_video_on, s1_in_board, s1_side_left, s1_on_hline, s1_on_vline, s1_is_star, s1_cur_play, s1_ai_busy, s1_game_over, s1_ai_mode, s1_human_color : STD_LOGIC := '0';
    signal s1_cell_r, s1_cell_c, s1_cursor_r, s1_cursor_c : unsigned(3 downto 0) := (others => '0');
    signal s1_cell_idx, s1_last_iv : unsigned(7 downto 0) := (others => '0');
    signal s1_dx, s1_dy : signed(5 downto 0) := (others => '0');
    signal s1_adx, s1_ady : unsigned(4 downto 0) := (others => '0');
    signal s1_px, s1_py : unsigned(9 downto 0) := (others => '0');
    signal s1_winner, s1_game_state : STD_LOGIC_VECTOR(1 downto 0) := "00";

    signal s2_video_on, s2_in_board, s2_side_left, s2_on_hline, s2_on_vline, s2_is_star, s2_cur_play, s2_ai_busy, s2_game_over, s2_ai_mode, s2_human_color : STD_LOGIC := '0';
    signal s2_cell_r, s2_cell_c, s2_cursor_r, s2_cursor_c : unsigned(3 downto 0) := (others => '0');
    signal s2_cell_idx, s2_last_iv : unsigned(7 downto 0) := (others => '0');
    signal s2_cell_val, s2_winner, s2_game_state : STD_LOGIC_VECTOR(1 downto 0) := "00";
    signal s2_dist2 : unsigned(9 downto 0) := (others => '0');
    signal s2_maxd : unsigned(4 downto 0) := (others => '0');
    signal s2_px, s2_py : unsigned(9 downto 0) := (others => '0');

    type char_bmp_t is array(0 to 6) of std_logic_vector(0 to 4);
    function get_char_pixel(char_idx : integer; cx : integer; cy : integer) return std_logic is
        constant C_S : char_bmp_t := ("01110", "10000", "10000", "01110", "00001", "00001", "01110");
        constant C_T : char_bmp_t := ("11111", "00100", "00100", "00100", "00100", "00100", "00100");
        constant C_A : char_bmp_t := ("01110", "10001", "10001", "11111", "10001", "10001", "10001");
        constant C_R : char_bmp_t := ("11110", "10001", "10001", "11110", "10100", "10010", "10001");
        constant C_P : char_bmp_t := ("11110", "10001", "10001", "11110", "10000", "10000", "10000");
        constant C_1 : char_bmp_t := ("00100", "01100", "10100", "00100", "00100", "00100", "11111");
        constant C_2 : char_bmp_t := ("01110", "10001", "00001", "00110", "01000", "10000", "11111");
        constant C_W : char_bmp_t := ("10001", "10001", "10001", "10101", "10101", "11011", "10001");
        constant C_I : char_bmp_t := ("01110", "00100", "00100", "00100", "00100", "00100", "01110");
        constant C_N : char_bmp_t := ("10001", "11001", "10101", "10011", "10001", "10001", "10001");
        constant C_D : char_bmp_t := ("11110", "10001", "10001", "10001", "10001", "10001", "11110");
        constant C_Y : char_bmp_t := ("10001", "10001", "01010", "00100", "00100", "00100", "00100");
        constant C_O : char_bmp_t := ("01110", "10001", "10001", "10001", "10001", "10001", "01110");
        constant C_U : char_bmp_t := ("10001", "10001", "10001", "10001", "10001", "10001", "01110");
        variable row : std_logic_vector(0 to 4);
    begin
        if cy < 0 or cy > 6 or cx < 0 or cx > 4 then return '0'; end if;
        case char_idx is
            when 0 => row := C_S(cy); when 1 => row := C_T(cy); when 2 => row := C_A(cy);
            when 3 => row := C_R(cy); when 4 => row := C_P(cy); when 5 => row := C_1(cy);
            when 6 => row := C_2(cy); when 7 => row := C_W(cy); when 8 => row := C_I(cy);
            when 9 => row := C_N(cy); when 10=> row := C_D(cy); when 11=> row := C_Y(cy);
            when 12=> row := C_O(cy); when 13=> row := C_U(cy);
            when others => return '0';
        end case;
        return row(cx);
    end function;

begin
    process(clk)
        variable px_v, py_v, bx_v, c_c_v, c_r_v, in_cx, in_cy, dx_v, dy_v : integer;
    begin
        if rising_edge(clk) then
            px_v := to_integer(unsigned(pixel_x)); py_v := to_integer(unsigned(pixel_y));
            s1_video_on <= video_on; s1_px <= unsigned(pixel_x); s1_py <= unsigned(pixel_y);
            s1_cursor_r <= unsigned(cursor_row); s1_cursor_c <= unsigned(cursor_col);
            s1_last_iv <= unsigned(last_idx); s1_cur_play <= current_player; s1_ai_busy <= ai_busy;
            s1_game_over <= game_over; s1_winner <= winner; s1_game_state <= game_state; 
            s1_ai_mode <= ai_mode; s1_human_color <= human_color;

            if px_v >= BOARD_X_OFF and px_v < BOARD_X_OFF + 15 * CELL_SIZE and py_v < 15 * CELL_SIZE then
                s1_in_board <= '1'; s1_side_left <= '0';
                bx_v := px_v - BOARD_X_OFF; c_c_v := bx_v / CELL_SIZE; c_r_v := py_v / CELL_SIZE;
                in_cx := bx_v mod CELL_SIZE; in_cy := py_v mod CELL_SIZE;
                dx_v := in_cx - HALF_CELL; dy_v := in_cy - HALF_CELL;
                s1_cell_r <= to_unsigned(c_r_v, 4); s1_cell_c <= to_unsigned(c_c_v, 4);
                s1_cell_idx <= to_unsigned(c_r_v * 15 + c_c_v, 8);
                s1_dx <= to_signed(dx_v, 6); s1_dy <= to_signed(dy_v, 6);
                if dx_v < 0 then s1_adx <= to_unsigned(-dx_v, 5); else s1_adx <= to_unsigned(dx_v, 5); end if;
                if dy_v < 0 then s1_ady <= to_unsigned(-dy_v, 5); else s1_ady <= to_unsigned(dy_v, 5); end if;
                if in_cy = HALF_CELL then s1_on_hline <= '1'; else s1_on_hline <= '0'; end if;
                if in_cx = HALF_CELL then s1_on_vline <= '1'; else s1_on_vline <= '0'; end if;
                if (c_r_v = 3 or c_r_v = 7 or c_r_v = 11) and (c_c_v = 3 or c_c_v = 7 or c_c_v = 11) 
                   and (abs(dx_v) <= 2) and (abs(dy_v) <= 2) then s1_is_star <= '1'; else s1_is_star <= '0'; end if;
            else
                s1_in_board <= '0';
                if px_v < BOARD_X_OFF then s1_side_left <= '1'; else s1_side_left <= '0'; end if;
                s1_cell_r <= (others=>'0'); s1_cell_c <= (others=>'0'); s1_cell_idx <= (others=>'0');
                s1_dx <= (others=>'0'); s1_dy <= (others=>'0'); s1_adx <= (others=>'0'); s1_ady <= (others=>'0');
                s1_on_hline <= '0'; s1_on_vline <= '0'; s1_is_star <= '0';
            end if;
        end if;
    end process;

    process(clk)
        variable idx_i, dist_int : integer;
    begin
        if rising_edge(clk) then
            s2_video_on <= s1_video_on; s2_in_board <= s1_in_board; s2_side_left <= s1_side_left;
            s2_on_hline <= s1_on_hline; s2_on_vline <= s1_on_vline; s2_is_star <= s1_is_star;
            s2_cell_r <= s1_cell_r; s2_cell_c <= s1_cell_c; s2_cell_idx <= s1_cell_idx;
            s2_px <= s1_px; s2_py <= s1_py; s2_cursor_r <= s1_cursor_r; s2_cursor_c <= s1_cursor_c;
            s2_last_iv <= s1_last_iv; s2_cur_play <= s1_cur_play; s2_ai_busy <= s1_ai_busy;
            s2_game_over <= s1_game_over; s2_winner <= s1_winner; s2_game_state <= s1_game_state;
            s2_ai_mode <= s1_ai_mode; s2_human_color <= s1_human_color;

            idx_i := to_integer(s1_cell_idx);
            if s1_in_board = '1' then s2_cell_val <= board_in(2 * idx_i + 1 downto 2 * idx_i); else s2_cell_val <= "00"; end if;

            dist_int := to_integer(s1_dx) * to_integer(s1_dx) + to_integer(s1_dy) * to_integer(s1_dy);
            s2_dist2 <= to_unsigned(dist_int, 10);
            if s1_adx > s1_ady then s2_maxd <= s1_adx; else s2_maxd <= s1_ady; end if;
        end if;
    end process;

    process(clk)
        variable rv, gv, bv : STD_LOGIC_VECTOR(3 downto 0);
        variable dist_i, px_i, py_i, char_pos, f_cx, f_cy : integer;
        variable pixel_on : std_logic;
    begin
        if rising_edge(clk) then
            rv := x"0"; gv := x"0"; bv := x"0";
            if s2_video_on = '1' then
                px_i := to_integer(s2_px); py_i := to_integer(s2_py); dist_i := to_integer(s2_dist2);

                if s2_in_board = '0' then
                    rv := x"2"; gv := x"4"; bv := x"6";
                    if s2_side_left = '1' then
                        if px_i > 20 and px_i < 60 and py_i > 20 and py_i < 60 then
                            if s2_cur_play = '0' then rv := x"0"; gv := x"0"; bv := x"0"; else rv := x"F"; gv := x"F"; bv := x"F"; end if;
                        end if;
                    else
                        if s2_ai_busy = '1' and px_i > BOARD_X_OFF + 15 * CELL_SIZE + 5 and px_i < BOARD_X_OFF + 15 * CELL_SIZE + 25 and py_i > 10 and py_i < 30 then
                            rv := x"F"; gv := x"8"; bv := x"0";
                        end if;
                    end if;
                else
                    rv := x"C"; gv := x"9"; bv := x"4";
                    if s2_on_hline = '1' or s2_on_vline = '1' or s2_is_star = '1' then rv := x"2"; gv := x"1"; bv := x"0"; end if;
                    
                    if s2_cell_val = "01" then
                        if dist_i <= STONE_R2 then rv := x"0"; gv := x"0"; bv := x"0"; end if;
                    elsif s2_cell_val = "10" then
                        if dist_i <= STONE_R2 then rv := x"F"; gv := x"F"; bv := x"F";
                            if dist_i >= STONE_R2 - 52 then rv := x"4"; gv := x"4"; bv := x"4"; end if;
                        end if;
                    end if;
                    if s2_cell_idx = s2_last_iv and s2_cell_val /= "00" then
                        if dist_i <= LAST_R2 then rv := x"F"; gv := x"0"; bv := x"0"; end if;
                    end if;
                    if s2_cell_r = s2_cursor_r and s2_cell_c = s2_cursor_c then
                        if s2_maxd >= to_unsigned(CURSOR_IN, 5) and s2_maxd <= to_unsigned(CURSOR_OUT, 5) then
                            rv := x"F"; gv := x"8"; bv := x"0"; 
                        end if;
                    end if;
                end if;

                -- UI overlay
                if s2_game_state = "00" then
                    if py_i > 200 and py_i < 280 and px_i > 100 and px_i < 540 then
                        rv := x"0"; gv := x"8"; bv := x"0";
                        if py_i >= 212 and py_i < 268 and px_i >= 180 and px_i < 460 then
                            f_cy := (py_i - 212) / 8; char_pos := (px_i - 180) / 56; f_cx := ((px_i - 180) mod 56) / 8;
                            if f_cx < 5 then
                                pixel_on := '0';
                                if char_pos = 0 then pixel_on := get_char_pixel(0, f_cx, f_cy);
                                elsif char_pos = 1 then pixel_on := get_char_pixel(1, f_cx, f_cy);
                                elsif char_pos = 2 then pixel_on := get_char_pixel(2, f_cx, f_cy);
                                elsif char_pos = 3 then pixel_on := get_char_pixel(3, f_cx, f_cy);
                                elsif char_pos = 4 then pixel_on := get_char_pixel(1, f_cx, f_cy);
                                end if;
                                if pixel_on = '1' then rv := x"F"; gv := x"F"; bv := x"F"; end if;
                            end if;
                        end if;
                    end if;
                elsif s2_game_state = "10" then
                    if py_i > 200 and py_i < 280 and px_i > 100 and px_i < 540 then
                        if s2_winner = "01" then rv := x"0"; gv := x"0"; bv := x"0"; 
                        elsif s2_winner = "10" then rv := x"F"; gv := x"F"; bv := x"F";
                        else rv := x"6"; gv := x"6"; bv := x"6"; end if;
                        
                        if py_i >= 212 and py_i < 268 then
                            f_cy := (py_i - 212) / 8;
                            if s2_ai_mode = '1' then
                                -- Result banner
                                if (s2_winner = "01" and s2_human_color = '0') or (s2_winner = "10" and s2_human_color = '1') then
                                    if px_i >= 124 and px_i < 516 then -- YOU WIN
                                        char_pos := (px_i - 124) / 56; f_cx := ((px_i - 124) mod 56) / 8;
                                        if f_cx < 5 then
                                            pixel_on := '0';
                                            if char_pos = 0 then pixel_on := get_char_pixel(11, f_cx, f_cy);
                                            elsif char_pos = 1 then pixel_on := get_char_pixel(12, f_cx, f_cy);
                                            elsif char_pos = 2 then pixel_on := get_char_pixel(13, f_cx, f_cy);
                                            elsif char_pos = 4 then pixel_on := get_char_pixel(7, f_cx, f_cy);
                                            elsif char_pos = 5 then pixel_on := get_char_pixel(8, f_cx, f_cy);
                                            elsif char_pos = 6 then pixel_on := get_char_pixel(9, f_cx, f_cy);
                                            end if;
                                            if pixel_on = '1' then 
                                                if s2_winner = "01" then rv := x"F"; gv := x"F"; bv := x"F"; else rv := x"0"; gv := x"0"; bv := x"0"; end if;
                                            end if;
                                        end if;
                                    end if;
                                elsif s2_winner = "01" or s2_winner = "10" then
                                    if px_i >= 152 and px_i < 488 then -- AI WIN
                                        char_pos := (px_i - 152) / 56; f_cx := ((px_i - 152) mod 56) / 8;
                                        if f_cx < 5 then
                                            pixel_on := '0';
                                            if char_pos = 0 then pixel_on := get_char_pixel(2, f_cx, f_cy);
                                            elsif char_pos = 1 then pixel_on := get_char_pixel(8, f_cx, f_cy);
                                            elsif char_pos = 3 then pixel_on := get_char_pixel(7, f_cx, f_cy);
                                            elsif char_pos = 4 then pixel_on := get_char_pixel(8, f_cx, f_cy);
                                            elsif char_pos = 5 then pixel_on := get_char_pixel(9, f_cx, f_cy);
                                            end if;
                                            if pixel_on = '1' then 
                                                if s2_winner = "01" then rv := x"F"; gv := x"F"; bv := x"F"; else rv := x"0"; gv := x"0"; bv := x"0"; end if;
                                            end if;
                                        end if;
                                    end if;
                                else
                                    if px_i >= 208 and px_i < 432 then -- DRAW
                                        char_pos := (px_i - 208) / 56; f_cx := ((px_i - 208) mod 56) / 8;
                                        if f_cx < 5 then
                                            pixel_on := '0';
                                            if char_pos = 0 then pixel_on := get_char_pixel(10, f_cx, f_cy);
                                            elsif char_pos = 1 then pixel_on := get_char_pixel(3, f_cx, f_cy);
                                            elsif char_pos = 2 then pixel_on := get_char_pixel(2, f_cx, f_cy);
                                            elsif char_pos = 3 then pixel_on := get_char_pixel(7, f_cx, f_cy);
                                            end if;
                                            if pixel_on = '1' then rv := x"F"; gv := x"F"; bv := x"F"; end if;
                                        end if;
                                    end if;
                                end if;
                            else
                                if s2_winner = "01" or s2_winner = "10" then
                                    if px_i >= 152 and px_i < 488 then -- P1/P2 WIN
                                        char_pos := (px_i - 152) / 56; f_cx := ((px_i - 152) mod 56) / 8;
                                        if f_cx < 5 then
                                            pixel_on := '0';
                                            if char_pos = 0 then pixel_on := get_char_pixel(4, f_cx, f_cy);
                                            elsif char_pos = 1 then 
                                                if s2_winner = "01" then pixel_on := get_char_pixel(5, f_cx, f_cy); else pixel_on := get_char_pixel(6, f_cx, f_cy); end if;
                                            elsif char_pos = 3 then pixel_on := get_char_pixel(7, f_cx, f_cy);
                                            elsif char_pos = 4 then pixel_on := get_char_pixel(8, f_cx, f_cy);
                                            elsif char_pos = 5 then pixel_on := get_char_pixel(9, f_cx, f_cy);
                                            end if;
                                            if pixel_on = '1' then 
                                                if s2_winner = "01" then rv := x"F"; gv := x"F"; bv := x"F"; else rv := x"0"; gv := x"0"; bv := x"0"; end if;
                                            end if;
                                        end if;
                                    end if;
                                else
                                    if px_i >= 208 and px_i < 432 then
                                        char_pos := (px_i - 208) / 56; f_cx := ((px_i - 208) mod 56) / 8;
                                        if f_cx < 5 then
                                            pixel_on := '0';
                                            if char_pos = 0 then pixel_on := get_char_pixel(10, f_cx, f_cy);
                                            elsif char_pos = 1 then pixel_on := get_char_pixel(3, f_cx, f_cy);
                                            elsif char_pos = 2 then pixel_on := get_char_pixel(2, f_cx, f_cy);
                                            elsif char_pos = 3 then pixel_on := get_char_pixel(7, f_cx, f_cy);
                                            end if;
                                            if pixel_on = '1' then rv := x"F"; gv := x"F"; bv := x"F"; end if;
                                        end if;
                                    end if;
                                end if;
                            end if;
                        end if;
                    end if;
                end if;
            end if;
            vga_r <= rv; vga_g <= gv; vga_b <= bv;
        end if;
    end process;
end Behavioral;