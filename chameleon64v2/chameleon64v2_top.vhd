-- -----------------------------------------------------------------------
--
-- Toplevel file for Turbo Chameleon 64 V2 (Cyclone 10 LP)
--
-- Follows chameleon64/chameleon64_top.vhd (V1) feature for feature:
-- OSD visibility snoop, C64 keys gated by the menu, PS/2 mouse,
-- USB debug/reconfig link and freeze+reset back to the menu. As on V1,
-- the C64 core does not use the RTC or the Chameleon's IEC port.
-- The V1 CPLD mux is replaced by the V2 I/O blocks:
-- chameleon2_io (cartridge port, C64 keyboard/joysticks),
-- chameleon2_io_ps2iec (PS/2 and IEC inputs) and chameleon2_io_shiftreg
-- (PS/2 outputs, LEDs, reset lines). SPI, RTC and IEC outputs are
-- direct FPGA pins on V2.
--
-- NOT YET TESTED ON V2 HARDWARE.
--
-- -----------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.numeric_std.ALL;

library work;
use work.demistify_config_pkg.all;

-- -----------------------------------------------------------------------

entity chameleon64v2_top is
port (
-- Clocks
	clk50m : in std_logic;
	phi2_n : in std_logic;
	dotclk_n : in std_logic;

-- Buttons
	usart_cts : in std_logic;  -- Left button
	freeze_btn : in std_logic; -- Middle button
	reset_btn : in std_logic;  -- Right button

-- PS/2, IEC, LEDs
	iec_present : in std_logic;

	ps2iec_sel : out std_logic;
	ps2iec : in unsigned(3 downto 0);

	ser_out_clk : out std_logic;
	ser_out_dat : out std_logic;
	ser_out_rclk : out std_logic;

	iec_clk_out : out std_logic;
	iec_srq_out : out std_logic;
	iec_atn_out : out std_logic;
	iec_dat_out : out std_logic;

-- SPI, Flash and SD-Card
	flash_cs : out std_logic;
	rtc_cs : out std_logic;
	mmc_cs : out std_logic;
	mmc_cd : in std_logic;
	mmc_wp : in std_logic;
	spi_clk : out std_logic;
	spi_miso : in std_logic;
	spi_mosi : out std_logic;

-- Clock port
	clock_ior : out std_logic;
	clock_iow : out std_logic;

-- C64 bus
	reset_in : in std_logic;

	ioef : in std_logic;
	romlh : in std_logic;

	dma_out : out std_logic;
	game_out : out std_logic;
	exrom_out : out std_logic;

	irq_in : in std_logic;
	irq_out : out std_logic;
	nmi_in : in std_logic;
	nmi_out : out std_logic;
	ba_in : in std_logic;
	rw_in : in std_logic;
	rw_out : out std_logic;

	sa_dir : out std_logic;
	sa_oe : out std_logic;
	sa15_out : out std_logic;
	low_a : inout unsigned(15 downto 0);

	sd_dir : out std_logic;
	sd_oe : out std_logic;
	low_d : inout unsigned(7 downto 0);

-- SDRAM
	ram_clk : out std_logic;
	ram_ldqm : out std_logic;
	ram_udqm : out std_logic;
	ram_ras : out std_logic;
	ram_cas : out std_logic;
	ram_we : out std_logic;
	ram_ba : out std_logic_vector(1 downto 0);
	ram_a : out std_logic_vector(12 downto 0);
	ram_d : inout std_logic_vector(15 downto 0);

-- IR eye
	ir_data : in std_logic;

-- USB micro
	usart_clk : in std_logic;
	usart_rts : in std_logic;
	usart_rx : out std_logic;
	usart_tx : in std_logic;

-- Video output
	red : out unsigned(4 downto 0);
	grn : out unsigned(4 downto 0);
	blu : out unsigned(4 downto 0);
	hsync_n : out std_logic;
	vsync_n : out std_logic;

-- Audio output
	sigma_l : out std_logic;
	sigma_r : out std_logic
);
end entity;

-- -----------------------------------------------------------------------

architecture rtl of chameleon64v2_top is
	constant reset_cycles : integer := 131071;

-- System clocks
	signal clk_100 : std_logic;
	signal clk_50 : std_logic;
	signal pll_locked : std_logic;
	signal clk27 : std_logic;
	signal ena_1mhz : std_logic;

	signal guest_led : std_logic;
	-- OSD visibility (snooped from the controller's OSD enable command)
	signal osd_cnt     : unsigned(4 downto 0) := (others => '0');
	signal osd_sbuf    : std_logic_vector(6 downto 0) := (others => '0');
	signal osd_visible : std_logic := '0';
	signal osd_vis_s   : std_logic_vector(1 downto 0) := (others => '0');
	signal c64_keys_guest : std_logic_vector(63 downto 0);

-- Global signals
	signal reset_50m : std_logic;
	signal reset_100 : std_logic;
	signal reset : std_logic;
	signal reset_n : std_logic;

-- LEDs
	signal led_green : std_logic;
	signal led_red : std_logic;

-- Docking station
	signal no_clock : std_logic;
	signal docking_station : std_logic;
	signal docking_irq : std_logic;

-- PS/2 Keyboard
	signal ps2_keyboard_clk_in : std_logic;
	signal ps2_keyboard_dat_in : std_logic;
	signal ps2_keyboard_clk_out : std_logic;
	signal ps2_keyboard_dat_out : std_logic;

-- PS/2 Mouse
	signal ps2_mouse_clk_in: std_logic;
	signal ps2_mouse_dat_in: std_logic;
	signal ps2_mouse_clk_out: std_logic;
	signal ps2_mouse_dat_out: std_logic;

	signal intercept : std_logic;

-- internal SPI signals
	signal spi_do : std_logic;
	signal spi_toguest : std_logic;
	signal spi_fromguest : std_logic;
	signal spi_ss2 : std_logic;
	signal spi_ss3 : std_logic;
	signal spi_ss4 : std_logic;
	signal conf_data0 : std_logic;
	signal spi_clk_int : std_logic;

-- RS232 serial
	signal rs232_rxd : std_logic;
	signal rs232_txd : std_logic;
	signal midi_rxd : std_logic;

-- IO
	signal reset_btn_s : std_logic_vector(1 downto 0) := "11";
	signal freeze_btn_s : std_logic_vector(1 downto 0) := "11";
	signal button_reset_n : std_logic;
	signal c64_keys : unsigned(64 downto 0);
	signal c64_restore_key_n : std_logic;
	signal c64_joy1 : unsigned(6 downto 0);
	signal c64_joy2 : unsigned(6 downto 0);
	signal c64_joy3 : unsigned(6 downto 0);
	signal c64_joy4 : unsigned(6 downto 0);
	signal joy1 : unsigned(demistify_joybits-1 downto 0);
	signal joy2 : unsigned(demistify_joybits-1 downto 0);
	signal joy3 : unsigned(demistify_joybits-1 downto 0);
	signal joy4 : unsigned(demistify_joybits-1 downto 0);
	signal usb_req, usb_we : std_logic;
	signal usb_ack_s : std_logic_vector(1 downto 0) := "00";
	signal usb_a : unsigned(31 downto 0);
	signal usb_d : unsigned(7 downto 0) := (others => '0');
	signal usb_q : unsigned(7 downto 0);
	signal usb_reconfig : std_logic := '0';
	signal recfg_cnt : unsigned(22 downto 0) := (others => '0');
	signal dbg_ack_guest : std_logic;
	signal dbg_rdata_guest : std_logic_vector(7 downto 0);

-- Debounced buttons
	signal menu_button_n : std_logic;
	signal freeze_button_n : std_logic;

-- Amiga keyboard on docking station
	signal amiga_reset_n : std_logic;
	signal amiga_key : unsigned(7 downto 0);
	signal amiga_key_stb : std_logic;

	signal vga_hsync : std_logic;
	signal vga_vsync : std_logic;
	signal vga_red : std_logic_vector(7 downto 0);
	signal vga_green : std_logic_vector(7 downto 0);
	signal vga_blue : std_logic_vector(7 downto 0);

-- IEC: guest convention is '1' = released; V2 pins are '1' = pull low.
	signal iec_atn_in : std_logic;
	signal iec_dat_in : std_logic;
	signal iec_clk_in : std_logic;
	signal iec_srq_in : std_logic;
	signal iec_atn_out_g : std_logic;
	signal iec_dat_out_g : std_logic;
	signal iec_clk_out_g : std_logic;
	signal iec_srq_out_g : std_logic;
begin

-- -----------------------------------------------------------------------
-- Unused / fixed pins
-- -----------------------------------------------------------------------
	nmi_out <= '0';
	irq_out <= '0';
	flash_cs <= '1';
	-- the RTC chip (PCF2123, CE active high), read by the controller (CONFIG_RTC)
	rtc_cs <= '0';   -- the C64 core does not read the RTC chip (as on V1)

-- -----------------------------------------------------------------------
-- Clocks and PLL
-- -----------------------------------------------------------------------
	clocks: entity work.hostclocks
	port map
	(
		inclk0 => clk50m,
		c0 => clk_100,
		c1 => clk_50,
		locked => pll_locked
	);

	clk27pll : entity work.pll_50_27
	port map
	(
		inclk0 => clk50m,
		c0 => clk27,
		locked => open
	);

	my1mhz : entity work.chameleon_1mhz
	generic map (
		clk_ticks_per_usec => 100
	)
	port map(
		clk => clk_100,
		ena_1mhz => ena_1mhz,
		ena_1mhz_2 => open
	);

	-- Reset handling: power-up / PLL only. The reset button resets the
	-- C64 through C64_RESET_N and keeps the disks mounted.
	myReset : entity work.gen_reset
	generic map (
		resetCycles => reset_cycles
	)
	port map (
		clk => clk50m,
		enable => '1',
		button => not pll_locked,
		reset => reset_50m
	);

	process(clk_100)
	begin
		if rising_edge(clk_100) then
			reset_100 <= reset_50m;
			reset <= reset_100;
			reset_btn_s <= reset_btn_s(0) & reset_btn;
			freeze_btn_s <= freeze_btn_s(0) & freeze_btn;
			-- Synchronise outgoing IEC signals to clk_100, inverted for the V2 drivers
			iec_atn_out <= not iec_atn_out_g;
			iec_dat_out <= not iec_dat_out_g;
			iec_clk_out <= not iec_clk_out_g;
			iec_srq_out <= not iec_srq_out_g;
		end if;
	end process;
	button_reset_n <= reset_btn_s(1);

-- -----------------------------------------------------------------------
-- PS2IEC multiplexer
-- -----------------------------------------------------------------------
	io_ps2iec_inst : entity work.chameleon2_io_ps2iec
	port map (
		clk => clk_100,
		ps2iec_sel => ps2iec_sel,
		ps2iec => ps2iec,
		ps2_mouse_clk => ps2_mouse_clk_in,
		ps2_mouse_dat => ps2_mouse_dat_in,
		ps2_keyboard_clk => ps2_keyboard_clk_in,
		ps2_keyboard_dat => ps2_keyboard_dat_in,
		iec_clk => iec_clk_in,
		iec_srq => iec_srq_in,
		iec_atn => iec_atn_in,
		iec_dat => iec_dat_in
	);

-- -----------------------------------------------------------------------
-- LED, PS2 and reset shiftregister
-- -----------------------------------------------------------------------
	io_shiftreg_inst : entity work.chameleon2_io_shiftreg
	port map (
		clk => clk_100,
		ser_out_clk => ser_out_clk,
		ser_out_dat => ser_out_dat,
		ser_out_rclk => ser_out_rclk,
		reset_c64 => reset,
		reset_iec => reset,
		ps2_mouse_clk => ps2_mouse_clk_out,
		ps2_mouse_dat => ps2_mouse_dat_out,
		ps2_keyboard_clk => ps2_keyboard_clk_out,
		ps2_keyboard_dat => ps2_keyboard_dat_out,
		led_green => led_green,
		led_red => led_red
	);

-- -----------------------------------------------------------------------
-- Chameleon IO, docking station and cartridge port
-- -----------------------------------------------------------------------
	chameleon2_io_blk : block
	begin
		chameleon2_io_inst : entity work.chameleon2_io
		generic map (
			enable_docking_station => true,
			enable_cdtv_remote => false,
			enable_c64_joykeyb => true,
			enable_c64_4player => true
		)
		port map (
			clk => clk_100,
			ena_1mhz => ena_1mhz,
			phi2_n => phi2_n,
			dotclock_n => dotclk_n,
			reset => reset,
			ir_data => '1',
			clock_ior => clock_ior,
			clock_iow => clock_iow,
			ioef => ioef,
			romlh => romlh,
			dma_out => dma_out,
			game_out => game_out,
			exrom_out => exrom_out,
			ba_in => ba_in,
			rw_out => rw_out,
			sa_dir => sa_dir,
			sa_oe => sa_oe,
			sa15_out => sa15_out,
			low_a => low_a,
			sd_dir => sd_dir,
			sd_oe => sd_oe,
			low_d => low_d,
			no_clock => no_clock,
			docking_station => docking_station,
			docking_irq => docking_irq,
			joystick1 => c64_joy1,
			joystick2 => c64_joy2,
			joystick3 => c64_joy3,
			joystick4 => c64_joy4,
			keys => c64_keys(63 downto 0),
			restore_key_n => c64_restore_key_n,
			amiga_power_led => led_green,
			amiga_drive_led => led_red,
			amiga_reset_n => amiga_reset_n,
			amiga_trigger => amiga_key_stb,
			amiga_scancode => amiga_key,
			midi_rxd => midi_rxd,
			midi_txd => '1'
		);
	end block;

	rs232_rxd <= '1';

-- -----------------------------------------------------------------------
-- Input mapping
-- -----------------------------------------------------------------------
	mergeinputs : entity work.chameleon_mergeinputs
	generic map (
		joybits => demistify_joybits,
		button1=>demistify_button1,
		button2=>demistify_button2,
		button3=>demistify_button3,
		button4=>demistify_button4,
		button5=>demistify_button5,
		button6=>demistify_button6
	)
	port map (
		clk => clk_100,
		reset_n => reset_n,
		ena_1mhz => ena_1mhz,
		ir_data => ir_data,
		button_menu_n => usart_cts,
		button_freeze_n => freeze_btn_s(1),
		button_reset_n => button_reset_n,

		c64_joy1 => c64_joy1,
		c64_joy2 => c64_joy2,
		c64_joy3 => c64_joy3,
		c64_joy4 => c64_joy4,
		c64_keys => c64_keys(63 downto 0),
		c64_joykey_ena => osd_vis_s(1), -- C64 keys drive the menu only while it is shown

		c64_restore_in => nmi_in and c64_restore_key_n,
		c64_restore_out => c64_keys(64),

		joy1_out => joy1,
		joy2_out => joy2,
		joy3_out => joy3,
		joy4_out => joy4,
		menu_out_n => menu_button_n,
		freeze_out_n => freeze_button_n,

		usart_cts => '1',   -- USB link handled by chameleon_usb below
		usart_rxd => '1',
		usart_txd => open,
		usart_clk => '0'
	);

-- -----------------------------------------------------------------------
-- USB debug interface (chacocmd --dumpmem/--readmem/--writemem) and reconfig
-- -----------------------------------------------------------------------
	usb : entity work.chameleon_usb
	port map (
		clk => clk_100,
		req => usb_req,
		ack => usb_ack_s(1),
		we => usb_we,
		a => usb_a,
		d => usb_d,
		q => usb_q,
		reconfig => usb_reconfig,
		reconfig_slot => X"0",
		flashslot => open,
		serial_clk => usart_clk,
		serial_rxd => usart_tx,
		serial_txd => usart_rx,
		serial_cts_n => usart_rts,
		serial_debug_trigger => open,
		serial_debug_data => open,
		remote_reset => open
	);

	process(clk_100)
	begin
		if rising_edge(clk_100) then
			usb_ack_s <= usb_ack_s(0) & dbg_ack_guest;
			usb_d <= unsigned(dbg_rdata_guest);
			-- freeze + reset held together (~80 ms): back to the Chameleon menu (slot 0)
			if freeze_btn_s(1) = '0' and button_reset_n = '0' then
				if recfg_cnt(22) = '0' then
					recfg_cnt <= recfg_cnt + 1;
				end if;
			else
				recfg_cnt <= (others => '0');
			end if;
			usb_reconfig <= recfg_cnt(22);
		end if;
	end process;

-- -----------------------------------------------------------------------
-- Guest core
-- -----------------------------------------------------------------------
	spi_do <= spi_miso when spi_ss4='0' else 'Z';
	spi_fromguest <= spi_do;

	guest: COMPONENT c64_mist_top
	PORT map
	(
		CLOCK_27 => clk27,
		LED => guest_led,

		SDRAM_DQ => ram_d,
		SDRAM_A => ram_a,
		SDRAM_DQML => ram_ldqm,
		SDRAM_DQMH => ram_udqm,
		SDRAM_nWE => ram_we,
		SDRAM_nCAS => ram_cas,
		SDRAM_nRAS => ram_ras,
		SDRAM_BA => ram_ba,
		SDRAM_CLK => ram_clk,

		SPI_DO => spi_do,
		SPI_DI => spi_toguest,
		SPI_SCK => spi_clk_int,
		SPI_SS2	=> spi_ss2,
		SPI_SS3 => spi_ss3,
		SPI_SS4	=> spi_ss4,
		CONF_DATA0 => conf_data0,

		VGA_HS => vga_hsync,
		VGA_VS => vga_vsync,
		VGA_R => vga_red(7 downto 2),
		VGA_G => vga_green(7 downto 2),
		VGA_B => vga_blue(7 downto 2),

		C64_KEYS => c64_keys_guest,
		C64_RESTORE_N => c64_keys(64),
		C64_FREEZE_N => freeze_button_n, -- middle button
		C64_RESET_N => button_reset_n,    -- right button: machine reset, disks stay mounted
		DBG_REQ => usb_req,
		DBG_WE => usb_we,
		DBG_ADDR => std_logic_vector(usb_a),
		DBG_WDATA => std_logic_vector(usb_q),
		DBG_RDATA => dbg_rdata_guest,
		DBG_ACK => dbg_ack_guest,

		AUDIO_L => sigma_l,
		AUDIO_R => sigma_r,
		UART_RX => '1',
		UART_TX => open
	);

	-- Track OSD visibility: same decode as the guest's osd.v (0x40 off / 0x41 on, on SS3).
	process(spi_clk_int, spi_ss3)
	begin
		if spi_ss3 = '1' then
			osd_cnt <= (others => '0');
		elsif rising_edge(spi_clk_int) then
			osd_sbuf <= osd_sbuf(5 downto 0) & spi_toguest;
			if osd_cnt < 15 then
				osd_cnt <= osd_cnt + 1;
			else
				osd_cnt <= to_unsigned(8, 5);
			end if;
			if osd_cnt = 7 and osd_sbuf(6 downto 3) = "0100" then
				osd_visible <= spi_toguest;
			end if;
		end if;
	end process;

	process(clk_100)
	begin
		if rising_edge(clk_100) then
			osd_vis_s <= osd_vis_s(0) & osd_visible;
		end if;
	end process;

	-- Real C64 keys go to the core only while the menu is hidden.
	c64_keys_guest <= (others => '1') when osd_vis_s(1) = '1' else std_logic_vector(c64_keys(63 downto 0));

	-- MiST LED is active-low (lit during disk activity); Chameleon LEDs are active-high.
	led_red <= not guest_led;
	led_green <= not spi_ss4;

	-- The C64 core does not use the Chameleon's IEC port (as on V1): lines released.
	iec_atn_out_g <= '1';
	iec_dat_out_g <= '1';
	iec_clk_out_g <= '1';
	iec_srq_out_g <= '1';

	-- V2: sync goes out as the guest produces it (V1 inverts it).
	red <= unsigned(vga_red(7 downto 3));
	grn <= unsigned(vga_green(7 downto 3));
	blu <= unsigned(vga_blue(7 downto 3));
	hsync_n <= vga_hsync;
	vsync_n <= vga_vsync;

	-- Pass internal signals to the external SPI pins
	spi_clk <= spi_clk_int;

	controller : entity work.substitute_mcu
	generic map (
		sysclk_frequency => 500,
		debug => false,
		jtag_uart => false,
		SPI_FASTBIT => 0,
		SPI_EXTERNALCLK => false -- V2 drives the SD card directly
	)
	port map (
		clk => clk_50,
		reset_in => not reset,
		reset_out => reset_n,

		-- SPI signals
		spi_miso => spi_miso,
		spi_mosi => spi_mosi,
		spi_clk => spi_clk_int,
		spi_cs => mmc_cs,
		spi_fromguest => spi_fromguest,
		spi_toguest => spi_toguest,
		spi_ss2 => spi_ss2,
		spi_ss3 => spi_ss3,
		spi_ss4 => spi_ss4,
		conf_data0 => conf_data0,
		spi_req => open,
		spi_ack => '1',

		-- PS/2 signals
		ps2k_clk_in => ps2_keyboard_clk_in,
		ps2k_dat_in => ps2_keyboard_dat_in,
		ps2k_clk_out => ps2_keyboard_clk_out,
		ps2k_dat_out => ps2_keyboard_dat_out,
		ps2m_clk_in => ps2_mouse_clk_in,
		ps2m_dat_in => ps2_mouse_dat_in,
		ps2m_clk_out => ps2_mouse_clk_out,
		ps2m_dat_out => ps2_mouse_dat_out,

		-- Joysticks
		joy1 => std_logic_vector(joy1),
		joy2 => std_logic_vector(joy2),
		joy3 => std_logic_vector(joy3),
		joy4 => std_logic_vector(joy4),

		buttons => (0=>menu_button_n,others=>'0'),

		-- UART
		rxd => rs232_rxd,
		txd => rs232_txd,

		intercept => intercept
	);

end architecture;
