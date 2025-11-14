// bilinear_core.sv
`timescale 1ns/1ps

module bilinear_core
  import fixed_pkg::*;
(
  input  pixel_t p00,
  input  pixel_t p10,
  input  pixel_t p01,
  input  pixel_t p11,
  input  q8_8_t  dx,    // 0.0 - 1.0 en Q8.8
  input  q8_8_t  dy,    // 0.0 - 1.0 en Q8.8
  output pixel_t p_out
);

  // 1.0 en Q8.8
  localparam q8_8_t ONE_Q8_8 = 16'h0100;

  // Pesos en X e Y
  q8_8_t wx0, wx1, wy0, wy1;
  q8_8_t w00, w10, w01, w11;

  // Píxeles en Q8.8
  q8_8_t p00_q, p10_q, p01_q, p11_q;

  // Términos ponderados y suma
  q8_8_t term00, term10, term01, term11;
  q8_8_t sum_q;

  always_comb begin
    // Pesos en X
    wx1 = dx;
    wx0 = ONE_Q8_8 - dx;

    // Pesos en Y
    wy1 = dy;
    wy0 = ONE_Q8_8 - dy;

    // Pesos combinados (w = wx * wy)
    w00 = mult_q8_8(wx0, wy0);
    w10 = mult_q8_8(wx1, wy0);
    w01 = mult_q8_8(wx0, wy1);
    w11 = mult_q8_8(wx1, wy1);

    // Píxeles a Q8.8
    p00_q = u8_to_q8_8(p00);
    p10_q = u8_to_q8_8(p10);
    p01_q = u8_to_q8_8(p01);
    p11_q = u8_to_q8_8(p11);

    // p*w en Q8.8
    term00 = mult_q8_8(p00_q, w00);
    term10 = mult_q8_8(p10_q, w10);
    term01 = mult_q8_8(p01_q, w01);
    term11 = mult_q8_8(p11_q, w11);

    // Suma total
    sum_q  = term00 + term10 + term01 + term11;
  end

  // Conversión final a u8
  assign p_out = q8_8_to_u8_sat(sum_q);

endmodule
