library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity GameFsm is
    Port (
        clk            : in  STD_LOGIC;
        rst            : in  STD_LOGIC;
        move_up        : in  STD_LOGIC;
        move_down      : in  STD_LOGIC;
        move_left      : in  STD_LOGIC;
        move_right     : in  STD_LOGIC;
        place_stone    : in  STD_LOGIC;
        clear_board    : in  STD_LOGIC;
        
        game_state_out : out STD_LOGIC_VECTOR(1 downto 0);

        ai_mode        : in  STD_LOGIC;
        ai_color       : in  STD_LOGIC; -- '0' = AI plays black, '1' = AI plays white
        ai_done        : in  STD_LOGIC;
        ai_best_idx    : in  STD_LOGIC_VECTOR(7 downto 0);
        ai_start       : out STD_LOGIC;
        ai_busy        : out STD_LOGIC;
        
        current_player : out STD_LOGIC;
        cursor_row     : out STD_LOGIC_VECTOR(3 downto 0);
        cursor_col     : out STD_LOGIC_VECTOR(3 downto 0);
        game_over      : out STD_LOGIC;
        winner         : out STD_LOGIC_VECTOR(1 downto 0);
        draw           : out STD_LOGIC;
        invalid_move   : out STD_LOGIC;
        last_idx_out   : out STD_LOGIC_VECTOR(7 downto 0);
        board_out      : out STD_LOGIC_VECTOR(449 downto 0)
    );
end GameFsm;

architecture Structural of GameFsm is
    type state_t is (
        S_START_SCREEN, S_PLAY, S_CHECK_WAIT, S_CHECK_RESULT, 
        S_AI_START, S_AI_WAIT, S_AI_VALIDATE, S_AI_SCAN, S_APPLY_WAIT, S_GAME_OVER
    );
    signal state_r : state_t := S_START_SCREEN;
    signal cursor_row_r : unsigned(3 downto 0) := to_unsigned(7, 4);
    signal cursor_col_r : unsigned(3 downto 0) := to_unsigned(7, 4);
    
    signal player_r : STD_LOGIC := '0';
    signal winner_r : STD_LOGIC_VECTOR(1 downto 0) := "00";
    signal draw_r : STD_LOGIC := '0';
    signal game_over_r : STD_LOGIC := '0';
    signal move_count_r : unsigned(7 downto 0) := (others => '0');
    signal last_idx_r : STD_LOGIC_VECTOR(7 downto 0) := (others => '0');
    signal last_stone_r : STD_LOGIC_VECTOR(1 downto 0) := "00";
    
    signal scan_idx_r : unsigned(7 downto 0) := (others => '0');
    signal board_cell_idx : STD_LOGIC_VECTOR(7 downto 0);
    signal board_cell_val : STD_LOGIC_VECTOR(1 downto 0);
    signal board_place_en : STD_LOGIC := '0';
    signal board_place_idx : STD_LOGIC_VECTOR(7 downto 0) := (others => '0');
    signal board_place_val : STD_LOGIC_VECTOR(1 downto 0) := "00";
    signal board_flat_s : STD_LOGIC_VECTOR(449 downto 0);
    signal win_s : STD_LOGIC;

    function cell_at(board_v : STD_LOGIC_VECTOR(449 downto 0); idx_v : integer) return STD_LOGIC_VECTOR is
    begin
        return board_v(2 * idx_v + 1 downto 2 * idx_v);
    end function;

begin
    board_cell_idx <= std_logic_vector(to_unsigned(to_integer(cursor_row_r) * 15 + to_integer(cursor_col_r), 8));

    u_board : entity work.BoardState
        port map (
            clk => clk, rst => rst, clear => clear_board, 
            place_en => board_place_en, place_idx => board_place_idx, place_value => board_place_val, 
            cell_idx => board_cell_idx, cell_value => board_cell_val, board_flat => board_flat_s
        );

    u_win : entity work.WinChecker
        port map (clk => clk, board_in => board_flat_s, last_idx => last_idx_r, stone => last_stone_r, win => win_s);

    process(clk, rst)
        variable cursor_idx_v : integer;
        variable stone_v : STD_LOGIC_VECTOR(1 downto 0);
    begin
        if rst = '1' then
            state_r <= S_START_SCREEN;
            cursor_row_r <= to_unsigned(7, 4); cursor_col_r <= to_unsigned(7, 4);
            player_r <= '0'; winner_r <= "00"; draw_r <= '0'; game_over_r <= '0';
            move_count_r <= (others => '0'); last_idx_r <= (others => '0'); last_stone_r <= "00";
            board_place_en <= '0'; invalid_move <= '0';
        elsif rising_edge(clk) then
            board_place_en <= '0';
            invalid_move <= '0';
            
            if clear_board = '1' then
                state_r <= S_START_SCREEN;
                cursor_row_r <= to_unsigned(7, 4); cursor_col_r <= to_unsigned(7, 4);
                player_r <= '0'; winner_r <= "00"; draw_r <= '0'; game_over_r <= '0';
                move_count_r <= (others => '0'); last_idx_r <= (others => '0'); last_stone_r <= "00";
            else
                case state_r is
                    when S_START_SCREEN =>
                        if place_stone = '1' then
                            -- AI plays black: it makes the first move
                            if ai_mode = '1' and ai_color = '0' then
                                state_r <= S_AI_START;
                            else
                                state_r <= S_PLAY;
                            end if;
                        end if;
                        
                    when S_PLAY =>
                        if move_up = '1' and cursor_row_r > 0 then cursor_row_r <= cursor_row_r - 1; end if;
                        if move_down = '1' and cursor_row_r < 14 then cursor_row_r <= cursor_row_r + 1; end if;
                        if move_left = '1' and cursor_col_r > 0 then cursor_col_r <= cursor_col_r - 1; end if;
                        if move_right = '1' and cursor_col_r < 14 then cursor_col_r <= cursor_col_r + 1; end if;

                        if place_stone = '1' then
                            if board_cell_val = "00" then
                                cursor_idx_v := to_integer(cursor_row_r) * 15 + to_integer(cursor_col_r);
                                if player_r = '0' then stone_v := "01"; else stone_v := "10"; end if;
                                
                                board_place_en <= '1';
                                board_place_idx <= std_logic_vector(to_unsigned(cursor_idx_v, 8));
                                board_place_val <= stone_v;
                                last_idx_r <= std_logic_vector(to_unsigned(cursor_idx_v, 8));
                                last_stone_r <= stone_v;
                                move_count_r <= move_count_r + 1;
                                state_r <= S_APPLY_WAIT;
                            else
                                invalid_move <= '1';
                            end if;
                        end if;

                    when S_APPLY_WAIT => state_r <= S_CHECK_WAIT;
                    when S_CHECK_WAIT => state_r <= S_CHECK_RESULT;
                    when S_CHECK_RESULT =>
                        if win_s = '1' then
                            winner_r <= last_stone_r; game_over_r <= '1'; state_r <= S_GAME_OVER;
                        elsif move_count_r = 225 then
                            winner_r <= "00"; draw_r <= '1'; game_over_r <= '1'; state_r <= S_GAME_OVER;
                        else
                            player_r <= not player_r;
                            -- Start the AI if the next turn is the AI's
                            if ai_mode = '1' and (not player_r) = ai_color then
                                state_r <= S_AI_START;
                            else
                                state_r <= S_PLAY;
                            end if;
                        end if;

                    when S_AI_START => state_r <= S_AI_WAIT;
                    when S_AI_WAIT =>
                        if ai_done = '1' then state_r <= S_AI_VALIDATE; end if;
                        
                    when S_AI_VALIDATE =>
                        cursor_idx_v := to_integer(unsigned(ai_best_idx));
                        if cursor_idx_v <= 224 and cell_at(board_flat_s, cursor_idx_v) = "00" then
                            if player_r = '0' then stone_v := "01"; else stone_v := "10"; end if;
                            board_place_en <= '1';
                            board_place_idx <= ai_best_idx; board_place_val <= stone_v;
                            last_idx_r <= ai_best_idx; last_stone_r <= stone_v;
                            move_count_r <= move_count_r + 1;
                            state_r <= S_APPLY_WAIT;
                        else
                            scan_idx_r <= (others => '0');
                            state_r <= S_AI_SCAN;
                        end if;
                        
                    when S_AI_SCAN =>
                        if scan_idx_r > 224 then
                            winner_r <= "00"; draw_r <= '1'; game_over_r <= '1'; state_r <= S_GAME_OVER;
                        elsif cell_at(board_flat_s, to_integer(scan_idx_r)) = "00" then
                            if player_r = '0' then stone_v := "01"; else stone_v := "10"; end if;
                            board_place_en <= '1';
                            board_place_idx <= std_logic_vector(scan_idx_r); board_place_val <= stone_v;
                            last_idx_r <= std_logic_vector(scan_idx_r); last_stone_r <= stone_v;
                            move_count_r <= move_count_r + 1;
                            state_r <= S_APPLY_WAIT;
                        else
                            scan_idx_r <= scan_idx_r + 1;
                        end if;

                    when S_GAME_OVER => null; 
                end case;
            end if;
        end if;
    end process;

    game_state_out <= "00" when state_r = S_START_SCREEN else "10" when state_r = S_GAME_OVER else "01";

    ai_start <= '1' when state_r = S_AI_START else '0';
    ai_busy <= '1' when (state_r = S_AI_START or state_r = S_AI_WAIT or state_r = S_AI_VALIDATE or state_r = S_AI_SCAN) else '0';

    current_player <= player_r;
    cursor_row <= std_logic_vector(cursor_row_r);
    cursor_col <= std_logic_vector(cursor_col_r);
    game_over <= game_over_r;
    winner <= winner_r;
    draw <= draw_r;
    last_idx_out <= last_idx_r;
    board_out <= board_flat_s;
end Structural;