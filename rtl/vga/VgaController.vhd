library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity VgaController is
    Port (
        clk100mhz : in  STD_LOGIC;
        rst       : in  STD_LOGIC;
        hsync     : out STD_LOGIC;
        vsync     : out STD_LOGIC;
        video_on  : out STD_LOGIC;
        pix_en    : out STD_LOGIC;
        pixel_x   : out STD_LOGIC_VECTOR(9 downto 0);
        pixel_y   : out STD_LOGIC_VECTOR(9 downto 0)
    );
end VgaController;

architecture Behavioral of VgaController is
    constant H_VISIBLE : integer := 640;
    constant H_FP      : integer := 16;
    constant H_SYNC    : integer := 96;
    constant H_BP      : integer := 48;
    constant H_TOTAL   : integer := 800;

    constant V_VISIBLE : integer := 480;
    constant V_FP      : integer := 10;
    constant V_SYNC    : integer := 2;
    constant V_BP      : integer := 33;
    constant V_TOTAL   : integer := 525;

    signal pix_div_r : STD_LOGIC := '0';
    signal pix_en_r  : STD_LOGIC := '0';

    signal hcnt_r    : unsigned(9 downto 0) := (others => '0');
    signal vcnt_r    : unsigned(9 downto 0) := (others => '0');
begin

    -- Input clock is 50 MHz (divided from 100 MHz in GomokuTop).
    -- /2 here produces a 25 MHz pixel-enable for VGA 640x480@60Hz.
    process(clk100mhz, rst)
    begin
        if rst = '1' then
            pix_div_r <= '0';
            pix_en_r  <= '0';
        elsif rising_edge(clk100mhz) then
            pix_div_r <= not pix_div_r;
            pix_en_r  <= pix_div_r;
        end if;
    end process;

    process(clk100mhz, rst)
    begin
        if rst = '1' then
            hcnt_r <= (others => '0');
            vcnt_r <= (others => '0');
        elsif rising_edge(clk100mhz) then
            if pix_en_r = '1' then
                if hcnt_r = to_unsigned(H_TOTAL - 1, hcnt_r'length) then
                    hcnt_r <= (others => '0');
                    if vcnt_r = to_unsigned(V_TOTAL - 1, vcnt_r'length) then
                        vcnt_r <= (others => '0');
                    else
                        vcnt_r <= vcnt_r + 1;
                    end if;
                else
                    hcnt_r <= hcnt_r + 1;
                end if;
            end if;
        end if;
    end process;

    hsync <= '0' when (hcnt_r >= to_unsigned(H_VISIBLE + H_FP, hcnt_r'length)
                  and hcnt_r <  to_unsigned(H_VISIBLE + H_FP + H_SYNC, hcnt_r'length))
             else '1';

    vsync <= '0' when (vcnt_r >= to_unsigned(V_VISIBLE + V_FP, vcnt_r'length)
                  and vcnt_r <  to_unsigned(V_VISIBLE + V_FP + V_SYNC, vcnt_r'length))
             else '1';

    video_on <= '1' when (hcnt_r < to_unsigned(H_VISIBLE, hcnt_r'length)
                     and vcnt_r < to_unsigned(V_VISIBLE, vcnt_r'length))
                else '0';

    pix_en  <= pix_en_r;
    pixel_x <= std_logic_vector(hcnt_r);
    pixel_y <= std_logic_vector(vcnt_r);

end Behavioral;
