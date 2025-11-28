// fpga_bilinear_de1soc.sv
`timescale 1ns/1ps

module fpga_bilinear_de1soc
  import fixed_pkg::*;
(
  input  logic        CLOCK_50,
  input  logic [3:0]  KEY,   // KEY[0]=reset_n, KEY[1]=start, KEY[2]=step
  input  logic [9:0]  SW,
  output logic [9:0]  LEDR,
  // Displays de 7 segmentos (activos en bajo en la DE1-SoC)
  output logic [6:0]  HEX0,
  output logic [6:0]  HEX1,
  output logic [6:0]  HEX2,
  output logic [6:0]  HEX3,
  output logic [6:0]  HEX4,
  output logic [6:0]  HEX5
);

  // --------------------------------------------------------------------------
  // Reset y clock
  // --------------------------------------------------------------------------
  logic clk;
  logic rst_n;

  assign clk   = CLOCK_50;
  assign rst_n = KEY[0];     // KEY[0] activo en 0: presionado = reset

  // --------------------------------------------------------------------------
  // Señales del bus hacia dsa_bilinear_top
  // --------------------------------------------------------------------------
  logic        bus_wr, bus_rd;
  logic [7:0]  bus_addr;
  logic [31:0] bus_wdata;
  logic [31:0] bus_rdata;
  logic        bus_ready;

  // Registros internos para guardar STATUS y CYCLES leídos del bus
  logic [31:0] status_reg;
  logic [31:0] cycles_reg;

  // Modo desde switches
  logic mode_simd;   // SW[0]
  logic step_mode;   // SW[1]

  assign mode_simd = SW[0];
  assign step_mode = SW[1];

  // --------------------------------------------------------------------------
  // Instancia del acelerador
  // --------------------------------------------------------------------------
  localparam int IN_W      = 16;
  localparam int IN_H      = 16;
  localparam int SCALE_NUM = 1;
  localparam int SCALE_DEN = 2;
  localparam int LANES     = 4;

  dsa_bilinear_top #(
    .IN_W      (IN_W),
    .IN_H      (IN_H),
    .SCALE_NUM (SCALE_NUM),
    .SCALE_DEN (SCALE_DEN),
    .LANES     (LANES)
  ) u_top (
    .clk       (clk),
    .rst_n     (rst_n),
    .bus_wr    (bus_wr),
    .bus_rd    (bus_rd),
    .bus_addr  (bus_addr),
    .bus_wdata (bus_wdata),
    .bus_rdata (bus_rdata),
    .bus_ready (bus_ready)
  );

  // --------------------------------------------------------------------------
  // Detección de flancos en los botones de start/step
  // KEY[1] = start (activo en 0)
  // KEY[2] = step  (activo en 0)
  // --------------------------------------------------------------------------
  logic [2:0] key_prev;          // KEY[3:1] del ciclo anterior
  wire  [2:0] key_now = KEY[3:1];

  wire start_edge =  key_prev[0] & ~key_now[0]; // 1 -> 0 (KEY1)
  wire step_edge  =  key_prev[1] & ~key_now[1]; // 1 -> 0 (KEY2)

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      key_prev <= 3'b111;
    end else begin
      key_prev <= key_now;
    end
  end

  // --------------------------------------------------------------------------
  // Debug: ver si alguna vez se detectó START o STEP
  // --------------------------------------------------------------------------
  logic start_seen;
  logic step_seen;

  // Contador de pasos para modo stepping (visible en HEX cuando SW1=1)
  logic [15:0] step_count;

  // --------------------------------------------------------------------------
  // Sombra de CTRL y flag de "hay un write pendiente"
  // CTRL bits:
  //   [0] = start_pulse
  //   [1] = cfg_mode_simd
  //   [2] = cfg_step_mode
  //   [3] = step_pulse
  // --------------------------------------------------------------------------
  logic [31:0] ctrl_shadow;
  logic        ctrl_pending;

  // --------------------------------------------------------------------------
  // Máquina simple de bus con handshake en reads y writes
  // --------------------------------------------------------------------------
  typedef enum logic [2:0] {
    ST_RD_STATUS_REQ   = 3'd0,
    ST_RD_STATUS_WAIT  = 3'd1,
    ST_RD_CYC_REQ      = 3'd2,
    ST_RD_CYC_WAIT     = 3'd3,
    ST_WR_CTRL         = 3'd4
  } rd_state_t;

  rd_state_t rd_state;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bus_wr       <= 1'b0;
      bus_rd       <= 1'b0;
      bus_addr     <= 8'd0;
      bus_wdata    <= 32'd0;
      rd_state     <= ST_RD_STATUS_REQ;
      status_reg   <= 32'd0;
      cycles_reg   <= 32'd0;
      start_seen   <= 1'b0;
      step_seen    <= 1'b0;
      ctrl_shadow  <= 32'd0;
      ctrl_pending <= 1'b0;
      step_count   <= 16'd0;
    end else begin
      // Defaults por ciclo
      bus_wr <= 1'b0;
      bus_rd <= 1'b0;

      // Latches de debug
      if (start_edge)
        start_seen <= 1'b1;
      if (step_edge)
        step_seen  <= 1'b1;

      // Contador de pasos visible solo en modo stepping
      if (!step_mode || start_edge) begin
        // Si salimos de stepping o reiniciamos, reseteamos el contador
        step_count <= 16'd0;
      end else if (step_edge) begin
        step_count <= step_count + 16'd1;
      end

      // Captura de nuevas peticiones de CTRL
      if (start_edge) begin
        // Reset de vistas de STATUS/CYCLES para esta corrida
        status_reg       <= 32'd0;
        cycles_reg       <= 32'd0;

        ctrl_shadow       <= 32'd0;
        ctrl_shadow[0]    <= 1'b1;       // start_pulse
        ctrl_shadow[1]    <= mode_simd;  // modo
        ctrl_shadow[2]    <= step_mode;  // step_mode
        ctrl_pending      <= 1'b1;
      end else if (step_edge) begin
        ctrl_shadow       <= 32'd0;
        ctrl_shadow[1]    <= mode_simd;
        ctrl_shadow[2]    <= step_mode;
        ctrl_shadow[3]    <= 1'b1;       // step_pulse
        ctrl_pending      <= 1'b1;
      end

      // FSM del bus: siempre lee STATUS y CYCLES en loop
      case (rd_state)

        // ------------------------------------------------------
        // Leer STATUS (addr 0x04)
        // ------------------------------------------------------
        ST_RD_STATUS_REQ: begin
          if (ctrl_pending) begin
            rd_state  <= ST_WR_CTRL;
          end else begin
            bus_addr  <= 8'h04;   // ADDR_STATUS
            bus_rd    <= 1'b1;
            if (bus_ready) begin
              // OR acumulativo: cualquier bit que se ponga en 1 se queda pegado
              status_reg <= status_reg | bus_rdata;
              rd_state   <= ST_RD_CYC_REQ;
            end else begin
              rd_state   <= ST_RD_STATUS_WAIT;
            end
          end
        end

        ST_RD_STATUS_WAIT: begin
          bus_addr <= 8'h04;
          bus_rd   <= 1'b1;
          if (bus_ready) begin
            status_reg <= status_reg | bus_rdata;
            rd_state   <= ST_RD_CYC_REQ;
          end
        end

        // ------------------------------------------------------
        // Leer CYCLES (addr 0x08)
        // ------------------------------------------------------
        ST_RD_CYC_REQ: begin
          if (ctrl_pending) begin
            rd_state  <= ST_WR_CTRL;
          end else begin
            bus_addr  <= 8'h08;   // ADDR_CYCLES
            bus_rd    <= 1'b1;
            if (bus_ready) begin
              cycles_reg <= bus_rdata;
              rd_state   <= ST_RD_STATUS_REQ;
            end else begin
              rd_state   <= ST_RD_CYC_WAIT;
            end
          end
        end

        ST_RD_CYC_WAIT: begin
          bus_addr <= 8'h08;
          bus_rd   <= 1'b1;
          if (bus_ready) begin
            cycles_reg <= bus_rdata;
            rd_state   <= ST_RD_STATUS_REQ;
          end
        end

        // ------------------------------------------------------
        // Escritura de CTRL (addr 0x00) con handshake
        // ------------------------------------------------------
        ST_WR_CTRL: begin
          bus_addr  <= 8'h00;       // ADDR_CTRL
          bus_wdata <= ctrl_shadow;
          bus_wr    <= 1'b1;
          if (bus_ready) begin
            ctrl_pending    <= 1'b0;
            ctrl_shadow[0]  <= 1'b0; // limpiar pulsos por si acaso
            ctrl_shadow[3]  <= 1'b0;
            rd_state        <= ST_RD_STATUS_REQ;
          end
        end

        default: begin
          rd_state <= ST_RD_STATUS_REQ;
        end

      endcase
    end
  end

  // --------------------------------------------------------------------------
  // Decodificador de 7 segmentos (activo en bajo)
  // --------------------------------------------------------------------------
  function automatic logic [6:0] seven_seg(input logic [3:0] d);
    unique case (d)
      4'd0: seven_seg = 7'b1000000; // 0
      4'd1: seven_seg = 7'b1111001; // 1
      4'd2: seven_seg = 7'b0100100; // 2
      4'd3: seven_seg = 7'b0110000; // 3
      4'd4: seven_seg = 7'b0011001; // 4
      4'd5: seven_seg = 7'b0010010; // 5
      4'd6: seven_seg = 7'b0000010; // 6
      4'd7: seven_seg = 7'b1111000; // 7
      4'd8: seven_seg = 7'b0000000; // 8
      4'd9: seven_seg = 7'b0010000; // 9
      default: seven_seg = 7'b1111111; // todo apagado
    endcase
  endfunction

  // --------------------------------------------------------------------------
  // Conversión al valor que va al display:
  //   - step_mode = 0 -> mostramos cycles_reg (ciclos medidos por el DSA)
  //   - step_mode = 1 -> mostramos step_count (cuántos STEP se dieron)
  // --------------------------------------------------------------------------
  logic [3:0] digit0, digit1, digit2, digit3;

  always_comb begin
    int v;

    if (!step_mode)
      v = cycles_reg[15:0];
    else
      v = step_count;

    if (v < 0)
      v = 0;
    else if (v > 9999)
      v = 9999;

    digit0 = v % 10;  v = v / 10;  // unidades
    digit1 = v % 10;  v = v / 10;  // decenas
    digit2 = v % 10;  v = v / 10;  // centenas
    digit3 = v % 10;               // millares
  end

  // --------------------------------------------------------------------------
  // Salidas a LEDs y displays
  //   LEDR[0] = status_reg[0]
  //   LEDR[1] = status_reg[1]
  //   LEDR[2] = status_reg[2]
  //   LEDR[3] = vimos alguna vez START
  //   LEDR[4] = vimos alguna vez STEP
  // --------------------------------------------------------------------------
  always_comb begin
    // LEDs
    LEDR       = 10'd0;
    LEDR[0]    = status_reg[0];
    LEDR[1]    = status_reg[1];
    LEDR[2]    = status_reg[2];
    LEDR[3]    = start_seen;
    LEDR[4]    = step_seen;

    // 7 segmentos: activo en bajo
    HEX0 = seven_seg(digit0);  // unidades
    HEX1 = seven_seg(digit1);  // decenas
    HEX2 = seven_seg(digit2);  // centenas
    HEX3 = seven_seg(digit3);  // millares

    // Apagar HEX4 y HEX5
    HEX4 = 7'b1111111;
    HEX5 = 7'b1111111;
  end

endmodule
