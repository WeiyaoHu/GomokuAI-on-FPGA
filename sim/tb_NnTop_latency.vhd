-- tb_NnTop_latency.vhd
-- Measure one complete NnTop inference latency from the sampled start edge
-- to done='1'.  Set WEIGHTS_PATH and TEST_DIR to local absolute paths.

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.TEXTIO.ALL;
use IEEE.STD_LOGIC_TEXTIO.ALL;

entity tb_NnTop_latency is
end tb_NnTop_latency;

architecture sim of tb_NnTop_latency is

    constant WEIGHTS_PATH : string := "D:/vhdlcode/Final_Project/weights/";
    constant TEST_DIR     : string := "D:/vhdlcode/Final_Project/test_data/";
    constant CASE_IDX     : integer := 1;

    constant CLK_PERIOD   : time := 10 ns;  -- 100 MHz
    constant TIMEOUT_TIME : time := 50 ms;

    signal sim_done       : boolean := false;
    signal clk            : std_logic := '0';
    signal rst            : std_logic := '1';
    signal start          : std_logic := '0';
    signal board_in       : std_logic_vector(449 downto 0) := (others => '0');
    signal current_player : std_logic := '0';
    signal done           : std_logic;
    signal best_idx       : std_logic_vector(7 downto 0);

begin

    clk_proc : process
    begin
        while not sim_done loop
            clk <= '0';
            wait for CLK_PERIOD / 2;
            clk <= '1';
            wait for CLK_PERIOD / 2;
        end loop;
        wait;
    end process;

    u_dut : entity work.NnTop
        generic map (
            WEIGHTS_PATH => WEIGHTS_PATH
        )
        port map (
            clk            => clk,
            rst            => rst,
            start          => start,
            board_in       => board_in,
            current_player => current_player,
            done           => done,
            best_idx       => best_idx
        );

    stim_proc : process
        variable l            : line;
        variable cell         : std_logic_vector(1 downto 0);
        variable cp           : std_logic;
        variable expected_idx : integer;
        variable actual_idx   : integer;
        variable start_time   : time;
        variable latency_time : time;
        variable latency_ns   : integer;
        variable latency_cycles : integer;
        file f_in             : text;
        file f_exp            : text;
    begin
        ----------------------------------------------------------------------
        -- Load one realistic board from test_data.
        ----------------------------------------------------------------------
        file_open(f_in, TEST_DIR & "test_" & integer'image(CASE_IDX) & "_input.txt",
                  read_mode);

        for i in 0 to 224 loop
            loop
                exit when endfile(f_in);
                readline(f_in, l);
                next when l'length = 0;
                next when l(l'low) = '#';
                exit;
            end loop;
            read(l, cell);
            board_in(2*i+1 downto 2*i) <= cell;
        end loop;

        loop
            exit when endfile(f_in);
            readline(f_in, l);
            next when l'length = 0;
            next when l(l'low) = '#';
            exit;
        end loop;
        read(l, cp);
        current_player <= cp;
        file_close(f_in);

        file_open(f_exp, TEST_DIR & "test_" & integer'image(CASE_IDX) & "_expected.txt",
                  read_mode);
        loop
            exit when endfile(f_exp);
            readline(f_exp, l);
            next when l'length = 0;
            next when l(l'low) = '#';
            exit;
        end loop;
        read(l, expected_idx);
        file_close(f_exp);

        ----------------------------------------------------------------------
        -- Reset, then assert start before a rising edge so it is sampled once.
        ----------------------------------------------------------------------
        rst <= '1';
        wait for 5 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';

        wait until falling_edge(clk);
        report "=== NnTop single-inference latency test ===";
        report "case_idx=" & integer'image(CASE_IDX) &
               ", current_player=" & std_logic'image(cp) &
               ", expected_idx=" & integer'image(expected_idx);

        start <= '1';
        wait until rising_edge(clk);
        start_time := now;
        start <= '0';

        wait until done = '1' for TIMEOUT_TIME;

        if done /= '1' then
            report "FAIL: timed out waiting for done after " &
                   time'image(TIMEOUT_TIME) severity error;
            sim_done <= true;
            wait;
        end if;

        latency_time   := now - start_time;
        latency_ns     := latency_time / 1 ns;
        latency_cycles := latency_time / CLK_PERIOD;
        actual_idx     := to_integer(unsigned(best_idx));

        report "AI_SINGLE_INFERENCE_LATENCY_CYCLES=" &
               integer'image(latency_cycles);
        report "AI_SINGLE_INFERENCE_LATENCY_NS=" &
               integer'image(latency_ns);
        report "AI_SINGLE_INFERENCE_LATENCY_US=" &
               real'image(real(latency_ns) / 1000.0);
        report "AI_SINGLE_INFERENCE_LATENCY_MS=" &
               real'image(real(latency_ns) / 1000000.0);
        report "best_idx=" & integer'image(actual_idx);

        if actual_idx = expected_idx then
            report "PASS: output best_idx matches expected value.";
        else
            report "FAIL: expected best_idx=" & integer'image(expected_idx) &
                   ", got " & integer'image(actual_idx) severity error;
        end if;

        sim_done <= true;
        wait;
    end process;

end sim;
