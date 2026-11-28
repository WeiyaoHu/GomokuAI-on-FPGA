library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

library UNISIM;
use UNISIM.VComponents.all;

entity GomokuTop is
    Generic (
        WEIGHTS_PATH : string := "D:/DSS/Final_Project/weights/" -- absolute path, must end with '/'
    );
    Port (
        CLK100MHZ  : in  STD_LOGIC;
        CPU_RESETN : in  STD_LOGIC;
        
        SW         : in  STD_LOGIC_VECTOR(15 downto 0);
        BTNC       : in  STD_LOGIC;
        BTNU       : in  STD_LOGIC;
        BTND       : in  STD_LOGIC;
        BTNL       : in  STD_LOGIC;
        BTNR       : in  STD_LOGIC;
        
        PS2_CLK    : inout STD_LOGIC;
        PS2_DATA   : inout STD_LOGIC;
        
        LED        : out STD_LOGIC_VECTOR(15 downto 0);
        VGA_R      : out STD_LOGIC_VECTOR(3 downto 0);
        VGA_G      : out STD_LOGIC_VECTOR(3 downto 0);
        VGA_B      : out STD_LOGIC_VECTOR(3 downto 0);
        VGA_HS     : out STD_LOGIC;
        VGA_VS     : out STD_LOGIC
    );
end GomokuTop;

architecture Structural of GomokuTop is
    signal clk_div_pre : STD_LOGIC := '0';
    signal clk_sys     : STD_LOGIC;
    signal rst         : STD_LOGIC;

    signal btnc_pulse, btnu_pulse, btnd_pulse, btnl_pulse, btnr_pulse : STD_LOGIC;
    
    signal key_w_p, key_a_p, key_s_p, key_d_p : STD_LOGIC;
    signal key_up_p, key_dn_p, key_l_p, key_r_p : STD_LOGIC;
    signal key_space_p : STD_LOGIC;
    signal key_enter_p : STD_LOGIC;
    
    signal move_up_s, move_down_s, move_left_s, move_right_s, place_s : STD_LOGIC;

    signal ai_mode_s        : STD_LOGIC;
    signal ai_color_s       : STD_LOGIC;
    signal human_color_s    : STD_LOGIC;
    
    signal clear_board_s    : STD_LOGIC;
    signal place_stone_s    : STD_LOGIC;
    signal current_player_s : STD_LOGIC;
    signal cursor_row_s     : STD_LOGIC_VECTOR(3 downto 0);
    signal cursor_col_s     : STD_LOGIC_VECTOR(3 downto 0);
    signal game_over_s      : STD_LOGIC;
    signal winner_s         : STD_LOGIC_VECTOR(1 downto 0);
    signal draw_s           : STD_LOGIC;
    signal invalid_move_s   : STD_LOGIC;
    signal last_idx_s       : STD_LOGIC_VECTOR(7 downto 0);
    signal board_flat_s     : STD_LOGIC_VECTOR(449 downto 0);
    signal game_state_s     : STD_LOGIC_VECTOR(1 downto 0); 

    signal ai_start_s    : STD_LOGIC;
    signal ai_done_s     : STD_LOGIC;
    signal ai_best_idx_s : STD_LOGIC_VECTOR(7 downto 0);
    signal ai_busy_s     : STD_LOGIC;

    signal vga_hsync_s : STD_LOGIC;
    signal vga_vsync_s : STD_LOGIC;
    signal video_on_s  : STD_LOGIC;
    signal pix_en_s    : STD_LOGIC;
    signal pixel_x_s   : STD_LOGIC_VECTOR(9 downto 0);
    signal pixel_y_s   : STD_LOGIC_VECTOR(9 downto 0);

    signal invalid_blink : unsigned(23 downto 0) := (others => '0');

begin
    process(CLK100MHZ)
    begin
        if rising_edge(CLK100MHZ) then clk_div_pre <= not clk_div_pre; end if;
    end process;
    bufg_clk_sys : BUFG port map (I => clk_div_pre, O => clk_sys);

    rst <= (not CPU_RESETN) or SW(0);

    u_db_c : entity work.Debouncer generic map (CLK_FREQ_HZ => 50_000_000) port map (clk_sys, rst, BTNC, open, btnc_pulse);
    u_db_u : entity work.Debouncer generic map (CLK_FREQ_HZ => 50_000_000) port map (clk_sys, rst, BTNU, open, btnu_pulse);
    u_db_d : entity work.Debouncer generic map (CLK_FREQ_HZ => 50_000_000) port map (clk_sys, rst, BTND, open, btnd_pulse);
    u_db_l : entity work.Debouncer generic map (CLK_FREQ_HZ => 50_000_000) port map (clk_sys, rst, BTNL, open, btnl_pulse);
    u_db_r : entity work.Debouncer generic map (CLK_FREQ_HZ => 50_000_000) port map (clk_sys, rst, BTNR, open, btnr_pulse);

    u_kbd: entity work.Ps2Keyboard
        port map(
            clk => clk_sys, rst => rst, ps2_clk => PS2_CLK, ps2_data => PS2_DATA,
            key_w => key_w_p, key_a => key_a_p, key_s => key_s_p, key_d => key_d_p,
            key_up => key_up_p, key_dn => key_dn_p, key_l => key_l_p, key_r => key_r_p,
            key_spc => key_space_p, 
            key_ent => key_enter_p
        );

    human_color_s <= not SW(1);
    ai_color_s    <= SW(1);
    ai_mode_s     <= SW(15);

    process(clk_sys)
    begin
        if rising_edge(clk_sys) then
            if ai_mode_s = '1' then
                move_up_s    <= btnu_pulse or key_w_p or key_up_p;
                move_down_s  <= btnd_pulse or key_s_p or key_dn_p;
                move_left_s  <= btnl_pulse or key_a_p or key_l_p;
                move_right_s <= btnr_pulse or key_d_p or key_r_p;
            else
                if current_player_s = '0' then
                    move_up_s    <= btnu_pulse or key_w_p;
                    move_down_s  <= btnd_pulse or key_s_p;
                    move_left_s  <= btnl_pulse or key_a_p;
                    move_right_s <= btnr_pulse or key_d_p;
                else
                    move_up_s    <= btnu_pulse or key_up_p;
                    move_down_s  <= btnd_pulse or key_dn_p;
                    move_left_s  <= btnl_pulse or key_l_p;
                    move_right_s <= btnr_pulse or key_r_p;
                end if;
            end if;
            
            place_s <= btnc_pulse or key_space_p;
        end if;
    end process;

    place_stone_s <= place_s when game_over_s = '0' else '0';
    
    -- New game: Space after game over, or Enter at any time (back to the start screen)
    clear_board_s <= '1' when (game_over_s = '1' and place_s = '1') or (key_enter_p = '1') else '0';

    u_game : entity work.GameFsm
        port map (
            clk => clk_sys, rst => rst,
            move_up => move_up_s, move_down => move_down_s, move_left => move_left_s, move_right => move_right_s,
            place_stone => place_stone_s, clear_board => clear_board_s,
            game_state_out => game_state_s,
            ai_mode => ai_mode_s, ai_color => ai_color_s, ai_done => ai_done_s, ai_best_idx => ai_best_idx_s, 
            ai_start => ai_start_s, ai_busy => ai_busy_s,
            current_player => current_player_s, cursor_row => cursor_row_s, cursor_col => cursor_col_s,
            game_over => game_over_s, winner => winner_s, draw => draw_s, invalid_move => invalid_move_s,
            last_idx_out => last_idx_s, board_out => board_flat_s
        );

    u_ai : entity work.NnTop
        generic map (WEIGHTS_PATH => WEIGHTS_PATH)
        port map (
            clk => clk_sys, rst => rst, start => ai_start_s, board_in => board_flat_s,
            current_player => current_player_s, done => ai_done_s, best_idx => ai_best_idx_s
        );

    u_vga : entity work.VgaController
        port map (
            clk100mhz => clk_sys, rst => rst, hsync => vga_hsync_s, vsync => vga_vsync_s,
            video_on => video_on_s, pix_en => pix_en_s, pixel_x => pixel_x_s, pixel_y => pixel_y_s
        );

    u_render : entity work.BoardRenderer
        port map (
            clk => clk_sys, video_on => video_on_s, pixel_x => pixel_x_s, pixel_y => pixel_y_s,
            board_in => board_flat_s, cursor_row => cursor_row_s, cursor_col => cursor_col_s,
            last_idx => last_idx_s, current_player => current_player_s, ai_busy => ai_busy_s,
            game_over => game_over_s, winner => winner_s, 
            game_state => game_state_s, ai_mode => ai_mode_s, human_color => human_color_s,
            vga_r => VGA_R, vga_g => VGA_G, vga_b => VGA_B
        );

    VGA_HS <= vga_hsync_s; VGA_VS <= vga_vsync_s;

    process(clk_sys, rst)
    begin
        if rst = '1' then invalid_blink <= (others => '0');
        elsif rising_edge(clk_sys) then
            if invalid_move_s = '1' then invalid_blink <= to_unsigned(25_000_000, invalid_blink'length);
            elsif invalid_blink /= 0 then invalid_blink <= invalid_blink - 1; end if;
        end if;
    end process;

    LED(1 downto 0) <= "00";
    LED(2) <= game_over_s;
    LED(3) <= '1' when winner_s = "01" else '0';
    LED(4) <= '1' when winner_s = "10" else '0';
    LED(5) <= draw_s;
    LED(6) <= ai_busy_s;
    LED(7) <= '1' when invalid_blink /= 0 else '0';
    LED(14 downto 8) <= (others => '0');
    LED(15) <= ai_mode_s;
end Structural;