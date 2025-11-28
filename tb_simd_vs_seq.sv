// tb_simd_vs_seq.sv
`timescale 1ns/1ps

module tb_simd_vs_seq;
  import fixed_pkg::*;

  // Parametros
  localparam int IN_W      = 8;
  localparam int IN_H      = 4;
  localparam int SCALE_NUM = 1;
  localparam int SCALE_DEN = 2;
  localparam int LANES     = 4;

  localparam int OUT_W = (IN_W * SCALE_NUM) / SCALE_DEN;
  localparam int OUT_H = (IN_H * SCALE_NUM) / SCALE_DEN;

  logic clk;
  logic rst_n;

  // Secuencial
  logic start_seq, busy_seq, done_seq;

  // SIMD
  logic start_simd, busy_simd, done_simd;

  // Imagen de entrada
  reg [7:0] img_in [0:IN_H-1][0:IN_W-1];

  // Contadores de ciclos
  integer cycle;
  integer t_start_seq, t_end_seq;
  integer t_start_simd, t_end_simd;
  integer cycles_seq, cycles_simd;

  logic seq_done_recorded;
  logic simd_done_recorded;

  integer x, y;
  integer errors;

  // DUT secuencial
  bilinear_downscale_seq #(
    .IN_W      (IN_W),
    .IN_H      (IN_H),
    .SCALE_NUM (SCALE_NUM),
    .SCALE_DEN (SCALE_DEN)
  ) dut_seq (
	  .clk  (clk),
	  .rst_n(rst_n),
	  .ce   (1'b1),
	  .start(start_seq),
	  .busy (busy_seq),
	  .done (done_seq)
	);

  // DUT SIMD
  bilinear_downscale_simd #(
    .IN_W      (IN_W),
    .IN_H      (IN_H),
    .SCALE_NUM (SCALE_NUM),
    .SCALE_DEN (SCALE_DEN),
    .LANES     (LANES)
  ) dut_simd (
	  .clk  (clk),
	  .rst_n(rst_n),
	  .ce   (1'b1),
	  .start(start_simd),
	  .busy (busy_simd),
	  .done (done_simd)
	);

  // Clock 10 ns
  initial clk = 0;
  always #5 clk = ~clk;

  // Contador de ciclos global
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cycle <= 0;
    end else begin
      cycle <= cycle + 1;
    end
  end

  // Registro de tiempos de done
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      seq_done_recorded  <= 1'b0;
      simd_done_recorded <= 1'b0;
      t_end_seq          <= 0;
      t_end_simd         <= 0;
    end else begin
      if (done_seq && !seq_done_recorded) begin
        seq_done_recorded <= 1'b1;
        t_end_seq         <= cycle;
      end
      if (done_simd && !simd_done_recorded) begin
        simd_done_recorded <= 1'b1;
        t_end_simd         <= cycle;
      end
    end
  end

  // Inicializacion y prueba
  initial begin
    // Reset
    rst_n = 0;
    start_seq  = 0;
    start_simd = 0;
    errors = 0;
    t_start_seq  = 0;
    t_start_simd = 0;

    #50;
    rst_n = 1;

    // Imagen de entrada: patron simple
    // img_in[y][x] = y*40 + x*20 (solo para distinguir píxeles)
    for (y = 0; y < IN_H; y = y + 1) begin
      for (x = 0; x < IN_W; x = x + 1) begin
        img_in[y][x]          = y*8'd40 + x*8'd20;
        dut_seq.mem_in[y][x]  = pixel_t'(img_in[y][x]);
        dut_simd.mem_in[y][x] = pixel_t'(img_in[y][x]);
      end
    end

    // Lanzar ambos modulos a la vez
    @(posedge clk);
    start_seq      = 1;
    start_simd     = 1;
    t_start_seq    = cycle;
    t_start_simd   = cycle;
    @(posedge clk);
    start_seq      = 0;
    start_simd     = 0;

    // Esperar a que ambos terminen
    wait(done_seq  == 1);
    wait(done_simd == 1);
    @(posedge clk); // un ciclo extra para estabilizar

    // Comparar salidas pixel por pixel
    errors = 0;
    for (y = 0; y < OUT_H; y = y + 1) begin
      for (x = 0; x < OUT_W; x = x + 1) begin
        if (dut_seq.mem_out[y][x] !== dut_simd.mem_out[y][x]) begin
          $display("Mismatch en (%0d,%0d): seq=%0d, simd=%0d",
                   x, y, dut_seq.mem_out[y][x], dut_simd.mem_out[y][x]);
          errors = errors + 1;
        end
      end
    end

    // Calcular ciclos
    cycles_seq  = t_end_seq  - t_start_seq;
    cycles_simd = t_end_simd - t_start_simd;

    // Reporte final
    if (errors == 0) begin
      real speedup;
      speedup = cycles_seq;
      speedup = speedup / cycles_simd;

      $display("DATA OK: salidas secuencial y SIMD coinciden.");
      $display("Ciclos secuencial = %0d", cycles_seq);
      $display("Ciclos SIMD       = %0d", cycles_simd);
      $display("Speedup ~= %0f", speedup);
    end else begin
      $display("ERROR: %0d pixeles difieren entre secuencial y SIMD.", errors);
    end

    $stop;
  end

endmodule
