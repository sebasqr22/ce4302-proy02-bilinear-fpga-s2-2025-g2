

module bilinear_downscale_seq
  import fixed_pkg::*;
#(
  parameter int IN_W       = 16,
  parameter int IN_H       = 16,
  // scale = NUM / DEN  (ej: 1/2)
  parameter int SCALE_NUM  = 1,
  parameter int SCALE_DEN  = 2
)(
  input  logic clk,
  input  logic rst_n,
  input  logic ce,      
  input  logic start,
  output logic busy,
  output logic done
);

  // Tamaño de salida = in * scale
  localparam int OUT_W = (IN_W * SCALE_NUM) / SCALE_DEN;
  localparam int OUT_H = (IN_H * SCALE_NUM) / SCALE_DEN;

  // Memorias internas (modeladas como matrices)
  pixel_t mem_in [0:IN_H-1][0:IN_W-1];
  pixel_t mem_out[0:OUT_H-1][0:OUT_W-1];

  // Exponerlas para el testbench (via hierarchical access)
  // (No hay ports aquí, pero el tb puede hacer: dut.mem_in[y][x] = ...)

  // Coordenadas de salida
  int xo, yo;

  // Coordenadas fuente en Q8.8
  q8_8_t xi_q, yi_q;
  q8_8_t dx, dy;

  // Enteros de coordenadas fuente
  int x0, y0;
  int x0_clamped, y0_clamped;

  // Vecinos
  pixel_t p00, p10, p01, p11;
  pixel_t p_interp;

  // Estado de la FSM
  typedef enum logic [2:0] {
    S_IDLE,
    S_INIT,
    S_CALC_COORD,
    S_FETCH_PIXELS,
    S_INTERP,
    S_WRITE,
    S_NEXT,
    S_DONE
  } state_t;

  state_t state, next_state;

  // Instancia del núcleo bilineal
  bilinear_core u_core (
    .p00 (p00),
    .p10 (p10),
    .p01 (p01),
    .p11 (p11),
    .dx  (dx),
    .dy  (dy),
    .p_out(p_interp)
  );

  // Cálculo de coordenadas fuente (simple, usando parámetros)
  function automatic q8_8_t int_to_q8_8(input int i);
    int_to_q8_8 = q8_8_t'(i) <<< 8;
  endfunction

  // FSM secuencial
  always_ff @(posedge clk or negedge rst_n) begin
	  if (!rst_n) begin
		 state <= S_IDLE;
		 xo    <= 0;
		 yo    <= 0;
		 done  <= 1'b0;
		 busy  <= 1'b0;
	  end else if (ce) begin
		 // Solo avanzamos cuando ce=1
		 state <= next_state;
		 case (state)
			S_IDLE: begin
			  done <= 1'b0;
			  busy <= 1'b0;
			  if (start) begin
				 xo   <= 0;
				 yo   <= 0;
			  end
			end
  
        S_INIT: begin
          busy <= 1'b1;
        end

        S_CALC_COORD: begin
          // scale = NUM/DEN -> inv_scale = DEN/NUM
          // xi = xo * inv_scale, yi = yo * inv_scale
          // xi_q = xi * 256 = xo * DEN * 256 / NUM
          xi_q = q8_8_t'( (xo * SCALE_DEN * 256) / SCALE_NUM );
          yi_q = q8_8_t'( (yo * SCALE_DEN * 256) / SCALE_NUM );

          // Entero de la coordenada (floor)
          x0 = xi_q[15:8];
          y0 = yi_q[15:8];

          // Fracción (solo parte baja, como Q8.8 con parte entera = 0)
          dx = {8'd0, xi_q[7:0]};
          dy = {8'd0, yi_q[7:0]};

          // Clamping para no salirse (usamos x0, y0 como base de 2x2)
          if (x0 >= IN_W-1)
            x0_clamped = IN_W-2;
          else
            x0_clamped = x0;

          if (y0 >= IN_H-1)
            y0_clamped = IN_H-2;
          else
            y0_clamped = y0;
        end

        S_FETCH_PIXELS: begin
          p00 <= mem_in[y0_clamped    ][x0_clamped    ];
          p10 <= mem_in[y0_clamped    ][x0_clamped + 1];
          p01 <= mem_in[y0_clamped + 1][x0_clamped    ];
          p11 <= mem_in[y0_clamped + 1][x0_clamped + 1];
        end

        S_INTERP: begin
          // p_interp se calcula en la instancia combinacional
        end

        S_WRITE: begin
          mem_out[yo][xo] <= p_interp;
        end

        S_NEXT: begin
          if (xo == OUT_W-1) begin
            xo <= 0;
            if (yo == OUT_H-1)
              yo <= yo;       // se queda, pasamos a DONE
            else
              yo <= yo + 1;
          end else begin
            xo <= xo + 1;
          end
        end

        S_DONE: begin
			  done <= 1'b1;
			  busy <= 1'b0;
			end

			default: ;
		 endcase
	  end
	  // Si ce=0 no entra al case y todos los registros retienen su valor
	end


  always_comb begin
    next_state = state;
    case (state)
      S_IDLE: begin
        if (start)
          next_state = S_INIT;
      end
      S_INIT:         next_state = S_CALC_COORD;
      S_CALC_COORD:   next_state = S_FETCH_PIXELS;
      S_FETCH_PIXELS: next_state = S_INTERP;
      S_INTERP:       next_state = S_WRITE;
      S_WRITE:        next_state = S_NEXT;
      S_NEXT: begin
        if ((xo == OUT_W-1) && (yo == OUT_H-1))
          next_state = S_DONE;
        else
          next_state = S_CALC_COORD;
      end
      S_DONE: begin
        if (!start)
          next_state = S_IDLE;
      end
      default: next_state = S_IDLE;
    endcase
  end

endmodule
