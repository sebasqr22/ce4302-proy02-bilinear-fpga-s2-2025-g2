// fixed_pkg.sv
package fixed_pkg;

  // Píxel de 8 bits sin signo
  typedef logic [7:0]  pixel_t;

  // Q8.8 SIN signo (0.0 a ~255.996)
  typedef logic [15:0] q8_8_t;

  // Convierte un u8 a Q8.8: u -> u * 256
  function automatic q8_8_t u8_to_q8_8(input logic [7:0] u);
    u8_to_q8_8 = {u, 8'd0};   // [entero][frac] = [u][0]
  endfunction

  // Multiplicación Q8.8 * Q8.8 -> Q8.8 (unsigned)
  function automatic q8_8_t mult_q8_8(
    input q8_8_t a,
    input q8_8_t b
  );
    logic [31:0] tmp;
    tmp       = a * b;        // Q16.16
    mult_q8_8 = tmp[23:8];    // >> 8 -> Q8.8
  endfunction

  // Q8.8 -> u8 con redondeo (no hace falta saturar si pesos suman 1)
  function automatic logic [7:0] q8_8_to_u8_sat(input q8_8_t x);
    q8_8_t tmp;
    tmp = x + 16'h0080;       // +0.5 en Q8.8
    q8_8_to_u8_sat = tmp[15:8];
  endfunction

endpackage
