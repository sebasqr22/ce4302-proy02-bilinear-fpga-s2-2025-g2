// tb_bilinear_downscale_seq.sv
`timescale 1ns/1ps

module tb_bilinear_downscale_seq;
  import fixed_pkg::*;

  // Parámetros pequeñitos para probar
  localparam int IN_W      = 4;
  localparam int IN_H      = 4;
  localparam int SCALE_NUM = 1;
  localparam int SCALE_DEN = 2;

  localparam int OUT_W = (IN_W * SCALE_NUM) / SCALE_DEN;
  localparam int OUT_H = (IN_H * SCALE_NUM) / SCALE_DEN;

  // Señales
  logic clk;
  logic rst_n;
  logic start;
  logic busy;
  logic done;

  // DUT
  bilinear_downscale_seq #(
	  .IN_W      (IN_W),
	  .IN_H      (IN_H),
	  .SCALE_NUM (SCALE_NUM),
	  .SCALE_DEN (SCALE_DEN)
	) dut (
	  .clk  (clk),
	  .rst_n(rst_n),
	  .ce   (1'b1),   // siempre habilitado 
	  .start(start),
	  .busy (busy),
	  .done (done)
	);


  // Imagen de entrada / salida esperada
  // Usamos tipo básico reg [7:0] para que Quartus no moleste
  reg [7:0] img_in [0:IN_H-1][0:IN_W-1];
  reg [7:0] img_exp[0:OUT_H-1][0:OUT_W-1];

  // Índices y contadores
  integer x, y;
  integer errors;

  // Clock 10ns
  initial clk = 0;
  always #5 clk = ~clk;

  // Función de referencia usando real
  function automatic [7:0] bilinear_ref(
    input int xo,
    input int yo
  );
    real scale, inv_scale;
    real xi, yi;
    int  x0, y0;
    real dx, dy;
    real p00, p10, p01, p11;
    real w00, w10, w01, w11;
    real val;

    scale     = real'(SCALE_NUM) / real'(SCALE_DEN);
    inv_scale = 1.0 / scale;

    xi = xo * inv_scale;
    yi = yo * inv_scale;

    x0 = int'( $floor(xi) );
    y0 = int'( $floor(yi) );

    if (x0 >= IN_W-1) x0 = IN_W-2;
    if (y0 >= IN_H-1) y0 = IN_H-2;

    dx = xi - x0;
    dy = yi - y0;

    p00 = img_in[y0    ][x0    ];
    p10 = img_in[y0    ][x0 + 1];
    p01 = img_in[y0 + 1][x0    ];
    p11 = img_in[y0 + 1][x0 + 1];

    w00 = (1.0-dx)*(1.0-dy);
    w10 = (dx)*(1.0-dy);
    w01 = (1.0-dx)*(dy);
    w11 = (dx)*(dy);

    val = p00*w00 + p10*w10 + p01*w01 + p11*w11;

    if (val < 0.0)      val = 0.0;
    else if (val > 255) val = 255.0;

    bilinear_ref = $rtoi(val + 0.5);
  endfunction

  // Inicialización y prueba
  initial begin
    // Reset inicial
    clk   = 0;
    rst_n = 0;
    start = 0;
    errors = 0;

    #50;
    rst_n = 1;

    // Armar imagen de entrada (patrón simple)
    // img_in[y][x] = y*64 + x*32
    for (y = 0; y < IN_H; y = y + 1) begin
      for (x = 0; x < IN_W; x = x + 1) begin
        img_in[y][x]    = y*8'd64 + x*8'd32;
        dut.mem_in[y][x] = pixel_t'(img_in[y][x]);
      end
    end

    // Calcular esperados
    for (y = 0; y < OUT_H; y = y + 1) begin
      for (x = 0; x < OUT_W; x = x + 1) begin
        img_exp[y][x] = bilinear_ref(x, y);
      end
    end

    // Lanzar DUT
    @(posedge clk);
    start = 1;
    @(posedge clk);
    start = 0;

    // Esperar done
    wait(done == 1);
    @(posedge clk); // un ciclo extra

    // Comparar resultados
    errors = 0;
    for (y = 0; y < OUT_H; y = y + 1) begin
      for (x = 0; x < OUT_W; x = x + 1) begin
        if (dut.mem_out[y][x] !== img_exp[y][x]) begin
          $display("Mismatch en (%0d,%0d): got=%0d, exp=%0d",
                   x, y, dut.mem_out[y][x], img_exp[y][x]);
          errors = errors + 1;
        end
      end
    end

    if (errors == 0)
      $display("TEST PASS: todos los pixeles coinciden");
    else
      $display("TEST FAIL: %0d pixeles no coinciden", errors);

    $stop;
  end

endmodule
