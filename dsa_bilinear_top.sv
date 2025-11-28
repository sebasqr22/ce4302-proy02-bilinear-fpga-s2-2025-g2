// dsa_bilinear_top.sv
`timescale 1ns/1ps

module dsa_bilinear_top
  import fixed_pkg::*;
#(
  parameter int IN_W      = 16,
  parameter int IN_H      = 16,
  parameter int SCALE_NUM = 1,
  parameter int SCALE_DEN = 2,
  parameter int LANES     = 4
)(
  input  logic        clk,
  input  logic        rst_n,

  // Interfaz tipo bus simple (para JTAG/UART)
  input  logic        bus_wr,      // 1 ciclo: escribir registro
  input  logic        bus_rd,      // 1 ciclo: leer registro
  input  logic [7:0]  bus_addr,    // direccion (byte)
  input  logic [31:0] bus_wdata,   // dato desde PC
  output logic [31:0] bus_rdata,   // dato hacia PC
  output logic        bus_ready    // 1 ciclo: operación completada
);

  // ------------------------------------------------------------
  // 1) MAPA DE REGISTROS
  // ------------------------------------------------------------
  localparam [7:0] ADDR_CTRL    = 8'h00; // escritura/lectura
  localparam [7:0] ADDR_STATUS  = 8'h04; // solo lectura
  localparam [7:0] ADDR_CYCLES  = 8'h08; // solo lectura

  // CTRL[0] = start_pulse (escribir '1' lanza una corrida)
  // CTRL[1] = cfg_mode_simd (0=sec, 1=SIMD)
  // CTRL[2] = cfg_step_mode (0=run continuo, 1=stepping)
  // CTRL[3] = step_pulse (en modo step, avanzar 1 ciclo cuando se escribe '1')

  // STATUS[0] = run_mode_simd (modo efectivo)
  // STATUS[1] = core_busy
  // STATUS[2] = core_done

  // ------------------------------------------------------------
  // 2) REGISTROS DE CONFIG Y CONTROL
  // ------------------------------------------------------------

  logic cfg_mode_simd;   // modo seleccionado por la PC
  logic cfg_step_mode;   // 1 => stepping activado

  logic start_pulse;     // pulso de 1 ciclo para arrancar corrida
  logic step_req;        // "hay un step pendiente"

  logic run_mode_simd;   // modo realmente usado por la corrida actual

  // Señales de los cores
  logic ce_core;

  logic start_seq, start_simd;
  logic busy_seq, done_seq;
  logic busy_simd, done_simd;

  logic core_busy, core_done;

  // Performance counter de ciclos
  logic [31:0] cycles_counter;

  // ------------------------------------------------------------
  // 3) CE del core (usa step_req)
  // ------------------------------------------------------------

  // - si cfg_step_mode==0  => ce_core=1 siempre (run continuo)
  // - si cfg_step_mode==1  => ce_core=1 solo cuando step_req=1
  assign ce_core = (cfg_step_mode == 1'b0) ? 1'b1 : step_req;

  // ------------------------------------------------------------
  // 4) LOGICA DE BUS (escritura/lectura de registros + step_req)
  // ------------------------------------------------------------

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cfg_mode_simd  <= 1'b0;
      cfg_step_mode  <= 1'b0;
      start_pulse    <= 1'b0;
      step_req       <= 1'b0;
      bus_rdata      <= 32'd0;
      bus_ready      <= 1'b0;
    end else begin
      // defaults por ciclo
      start_pulse <= 1'b0;   // pulso de un solo ciclo
      bus_ready   <= 1'b0;

      // --- manejo "automático" de step_req ---
      // si NO estamos en modo step, limpiar cualquier step pendiente
      if (!cfg_step_mode) begin
        step_req <= 1'b0;
      end
      // si estamos en modo step y ce_core es 1 este ciclo,
      // significa que ya "consumimos" el step -> limpiar
      else if (cfg_step_mode && ce_core) begin
        step_req <= 1'b0;
      end
      // si no se cumplen las condiciones anteriores,
      // step_req se mantiene igual *a menos* que el bus lo cambie más abajo

      // Escrituras
      if (bus_wr) begin
        bus_ready <= 1'b1;
        unique case (bus_addr)
          ADDR_CTRL: begin
            // actualizamos configuracion
            cfg_mode_simd <= bus_wdata[1];
            cfg_step_mode <= bus_wdata[2];

            // lanzar corrida
            if (bus_wdata[0])
              start_pulse <= 1'b1;

            // pedir un step (solo tiene efecto si cfg_step_mode=1)
            if (bus_wdata[3])
              step_req <= 1'b1;   // <-- único sitio donde lo "seteamos"
          end

          default: ;
        endcase
      end

      // Lecturas
      if (bus_rd) begin
        bus_ready <= 1'b1;
        unique case (bus_addr)
          ADDR_CTRL: begin
            bus_rdata <= {28'd0, cfg_step_mode, cfg_mode_simd, 2'b00};
          end

          ADDR_STATUS: begin
            bus_rdata <= {29'd0, core_done, core_busy, run_mode_simd};
          end

          ADDR_CYCLES: begin
            bus_rdata <= cycles_counter;
          end

          default: begin
            bus_rdata <= 32'hDEAD_BEEF;
          end
        endcase
      end
    end
  end

  // ------------------------------------------------------------
  // 5) Seleccion de modo efectivo (run_mode_simd)
  // ------------------------------------------------------------

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run_mode_simd <= 1'b0;
    end else if (start_pulse) begin
      run_mode_simd <= cfg_mode_simd;
    end
  end

  // Start hacia cada core (pulso de un ciclo)
  assign start_seq  = start_pulse & ~cfg_mode_simd;
  assign start_simd = start_pulse &  cfg_mode_simd;

  // ------------------------------------------------------------
  // 6) INSTANCIAS DE LOS CORES
  // ------------------------------------------------------------

  bilinear_downscale_seq #(
    .IN_W      (IN_W),
    .IN_H      (IN_H),
    .SCALE_NUM (SCALE_NUM),
    .SCALE_DEN (SCALE_DEN)
  ) u_seq (
    .clk   (clk),
    .rst_n (rst_n),
    .ce    (ce_core),
    .start (start_seq),
    .busy  (busy_seq),
    .done  (done_seq)
  );

  bilinear_downscale_simd #(
    .IN_W      (IN_W),
    .IN_H      (IN_H),
    .SCALE_NUM (SCALE_NUM),
    .SCALE_DEN (SCALE_DEN),
    .LANES     (LANES)
  ) u_simd (
    .clk   (clk),
    .rst_n (rst_n),
    .ce    (ce_core),
    .start (start_simd),
    .busy  (busy_simd),
    .done  (done_simd)
  );

  // Multiplexar señales de estado según el modo que está corriendo
  assign core_busy = run_mode_simd ? busy_simd : busy_seq;
  assign core_done = run_mode_simd ? done_simd : done_seq;

  // ------------------------------------------------------------
  // 7) PERFORMANCE COUNTER BASICO: CICLOS
  // ------------------------------------------------------------

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cycles_counter <= 32'd0;
    end else begin
      if (start_pulse) begin
        cycles_counter <= 32'd0;
      end else if (core_busy) begin
        cycles_counter <= cycles_counter + 1;
      end
      // Cuando core_busy=0, el contador queda congelado
    end
  end

endmodule
