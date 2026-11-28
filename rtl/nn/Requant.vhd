-- Requant.vhd
-- Convert an INT32 accumulator value back to INT8 for the next layer.
-- Algorithm:   out_int8 = saturate( (acc * M_INT) >>> SHIFT_BITS )
--   - M_INT  is a per-layer constant equal to round(M * 2^SHIFT_BITS),
--     where M = (prev_act_scale * weight_scale) / out_scale  (see Python meta).
--   - SHIFT_BITS is typically 24 (gives ~17 bits of fractional precision).
--   - When USE_RELU = true, negative results are clamped to 0 (ReLU folded in).
-- This is a 2-cycle pipeline: mul -> shift_saturate.

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity Requant is
    Generic (
        M_INT       : integer := 0;        -- unsigned multiplier (set per layer)
        SHIFT_BITS  : integer := 24;       -- right shift after multiply
        USE_RELU    : boolean := true      -- clamp negatives to 0
    );
    Port (
        clk     : in  STD_LOGIC;
        rst     : in  STD_LOGIC;
        en      : in  STD_LOGIC;                       -- 1 = input valid this cycle
        acc_in  : in  STD_LOGIC_VECTOR(31 downto 0);  -- INT32 from MAC
        valid   : out STD_LOGIC;                       -- 1 = out_q valid this cycle
        out_q   : out STD_LOGIC_VECTOR(7 downto 0)    -- INT8 result
    );
end Requant;

architecture Behavioral of Requant is
    -- signed(32) * signed(32) returns signed(64) per numeric_std rules.
    constant PROD_W : integer := 64;

    signal acc_s    : signed(31 downto 0);
    signal m_s      : signed(31 downto 0);
    signal product  : signed(PROD_W-1 downto 0) := (others => '0');
    signal shifted  : signed(PROD_W-1 downto 0) := (others => '0');
    signal en_d1    : std_logic := '0';
    signal en_d2    : std_logic := '0';
    signal out_reg  : signed(7 downto 0) := (others => '0');
begin

    acc_s <= signed(acc_in);
    m_s   <= to_signed(M_INT, 32);   -- M_INT is positive, but signed for clean multiply

    process(clk, rst)
        variable shifted_v : signed(PROD_W-1 downto 0);
    begin
        if rst = '1' then
            product <= (others => '0');
            shifted <= (others => '0');
            out_reg <= (others => '0');
            en_d1   <= '0';
            en_d2   <= '0';
        elsif rising_edge(clk) then
            -- Stage 1: multiply
            en_d1   <= en;
            product <= acc_s * m_s;

            -- Stage 2: shift + saturate (+ optional ReLU)
            en_d2     <= en_d1;
            shifted_v := shift_right(product, SHIFT_BITS);
            if USE_RELU and shifted_v < 0 then
                out_reg <= (others => '0');
            elsif shifted_v >  127 then
                out_reg <= to_signed( 127, 8);
            elsif shifted_v < -128 then
                out_reg <= to_signed(-128, 8);
            else
                out_reg <= shifted_v(7 downto 0);
            end if;
        end if;
    end process;

    valid <= en_d2;
    out_q <= std_logic_vector(out_reg);

end Behavioral;
