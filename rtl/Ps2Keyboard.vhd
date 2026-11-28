library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity Ps2Keyboard is
    Port (
        clk      : in  STD_LOGIC;
        rst      : in  STD_LOGIC;
        ps2_clk  : inout STD_LOGIC;
        ps2_data : inout STD_LOGIC;
        
        -- One-cycle key-press pulses
        key_w    : out STD_LOGIC;
        key_a    : out STD_LOGIC;
        key_s    : out STD_LOGIC;
        key_d    : out STD_LOGIC;
        key_up   : out STD_LOGIC;
        key_dn   : out STD_LOGIC;
        key_l    : out STD_LOGIC;
        key_r    : out STD_LOGIC;
        key_spc  : out STD_LOGIC;
        key_ent  : out STD_LOGIC
    );
end Ps2Keyboard;

architecture Behavioral of Ps2Keyboard is
    signal ps2_clk_r  : std_logic_vector(2 downto 0) := "111";
    signal ps2_data_r : std_logic_vector(2 downto 0) := "111";
    signal clk_fall   : boolean;
    
    signal bit_cnt    : integer range 0 to 11 := 0;
    signal frame      : std_logic_vector(10 downto 0) := (others => '0');
    signal idle_timer : unsigned(15 downto 0) := (others => '0');
    
    type state_t is (IDLE, EXTENDED, BREAK_CODE, EXT_BREAK);
    signal state : state_t := IDLE;
begin
    ps2_clk <= 'Z';
    ps2_data <= 'Z';

    -- Input synchronizers
    process(clk)
    begin
        if rising_edge(clk) then
            ps2_clk_r  <= ps2_clk_r(1 downto 0) & ps2_clk;
            ps2_data_r <= ps2_data_r(1 downto 0) & ps2_data;
        end if;
    end process;
    
    clk_fall <= (ps2_clk_r(2) = '1' and ps2_clk_r(1) = '0');

    process(clk, rst)
        variable scan_code : std_logic_vector(7 downto 0);
    begin
        if rst = '1' then
            bit_cnt <= 0;
            state <= IDLE;
            idle_timer <= (others => '0');
            key_w <= '0'; key_a <= '0'; key_s <= '0'; key_d <= '0';
            key_up <= '0'; key_dn <= '0'; key_l <= '0'; key_r <= '0';
            key_spc <= '0'; key_ent <= '0';
        elsif rising_edge(clk) then
            key_w <= '0'; key_a <= '0'; key_s <= '0'; key_d <= '0';
            key_up <= '0'; key_dn <= '0'; key_l <= '0'; key_r <= '0';
            key_spc <= '0'; key_ent <= '0';

            -- Resync the frame if the PS/2 clock is idle for > 1 ms (50,000 cycles)
            if ps2_clk_r(1) = '1' then
                if idle_timer < 50000 then
                    idle_timer <= idle_timer + 1;
                else
                    if bit_cnt /= 0 then
                        bit_cnt <= 0;
                    end if;
                end if;
            else
                idle_timer <= (others => '0');
            end if;

            if clk_fall then
                frame(bit_cnt) <= ps2_data_r(1);
                
                if bit_cnt < 10 then
                    bit_cnt <= bit_cnt + 1;
                else
                    bit_cnt <= 0;
                    -- Valid frame: start bit frame(0) = '0', stop bit ps2_data_r(1) = '1'
                    if frame(0) = '0' and ps2_data_r(1) = '1' then
                        scan_code := frame(8 downto 1);
                        
                        -- Decode scan code
                        case state is
                            when IDLE =>
                                if scan_code = x"F0" then state <= BREAK_CODE;
                                elsif scan_code = x"E0" then state <= EXTENDED;
                                else
                                    -- Make code, regular keys
                                    if scan_code = x"1D" then key_w <= '1';
                                    elsif scan_code = x"1C" then key_a <= '1';
                                    elsif scan_code = x"1B" then key_s <= '1';
                                    elsif scan_code = x"23" then key_d <= '1';
                                    elsif scan_code = x"29" then key_spc <= '1';
                                    elsif scan_code = x"5A" then key_ent <= '1';
                                    end if;
                                end if;
                            when EXTENDED =>
                                if scan_code = x"F0" then state <= EXT_BREAK;
                                else
                                    -- Make code, extended keys (arrows)
                                    if scan_code = x"75" then key_up <= '1';
                                    elsif scan_code = x"72" then key_dn <= '1';
                                    elsif scan_code = x"6B" then key_l <= '1';
                                    elsif scan_code = x"74" then key_r <= '1';
                                    elsif scan_code = x"5A" then key_ent <= '1'; -- keypad Enter
                                    end if;
                                    state <= IDLE;
                                end if;
                            when BREAK_CODE => 
                                state <= IDLE;
                            when EXT_BREAK => 
                                state <= IDLE;
                        end case;
                    end if;
                end if;
            end if;
        end if;
    end process;
end Behavioral;