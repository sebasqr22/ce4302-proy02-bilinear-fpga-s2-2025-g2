// bilinear_downscale_simd.sv
`timescale 1ns/1ps

module bilinear_downscale_simd
  import fixed_pkg::*;
#(
  parameter int IN_W      = 16,
  parameter int IN_H      = 16,
  parameter int SCALE_NUM = 1,
  parameter int SCALE_DEN = 2,
  parameter int LANES     = 4      // N pixeles por ciclo
)(
  input  logic clk,
  input  logic rst_n,
  input  logic start,
  output logic busy,
  output logic done
);

  // Tam salida
  localparam int OUT_W = (IN_W * SCALE_NUM) / SCALE_DEN;
  localparam int OUT_H = (IN_H * SCALE_NUM) / SCALE_DEN;

  // Memorias internas
  pixel_t mem_in [0:IN_H-1][0:IN_W-1];
  pixel_t mem_out[0:OUT_H-1][0:OUT_W-1];

  // Coordenadas de salida
  int xo_base;   // pixel base del grupo SIMD en X
  int yo;        // fila actual de salida

  // Coordenada fuente en Y
  int    y0;
  int    y0_clamped;
  q8_8_t dy;

  // Coordenadas fuente en X por lane
  int    x0_lane      [0:LANES-1];
  int    x0_lane_clmp [0:LANES-1];
  q8_8_t dx_lane      [0:LANES-1];

  // Vecinos por lane
  pixel_t p00_lane[0:LANES-1];
  pixel_t p10_lane[0:LANES-1];
  pixel_t p01_lane[0:LANES-1];
  pixel_t p11_lane[0:LANES-1];

  // Salida interpolada por lane
  pixel_t p_out_lane[0:LANES-1];

  // Indices auxs para loops
  integer i;
  integer yi_tmp;
  integer xi_tmp;
  integer xo_lane;

  genvar g;
  generate
    for (g = 0; g < LANES; g = g + 1) begin : G_LANES
      bilinear_core u_core (
        .p00 (p00_lane[g]),
        .p10 (p10_lane[g]),
        .p01 (p01_lane[g]),
        .p11 (p11_lane[g]),
        .dx  (dx_lane[g]),
        .dy  (dy),
        .p_out(p_out_lane[g])
      );
    end
  endgenerate

  // Estados de la FSM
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

  // FSM secuencial
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state    <= S_IDLE;
      xo_base  <= 0;
      yo       <= 0;
      done     <= 1'b0;
      busy     <= 1'b0;
    end else begin
      state <= next_state;

      case (state)
        S_IDLE: begin
          done <= 1'b0;
          busy <= 1'b0;
          if (start) begin
            xo_base <= 0;
            yo      <= 0;
          end
        end

        S_INIT: begin
          busy <= 1'b1;
        end

        S_CALC_COORD: begin
          // Coordenada en Y
          yi_tmp = (yo * SCALE_DEN * 256) / SCALE_NUM; // Q8.8 en entero
          y0     = yi_tmp >> 8;
          dy     = {8'd0, yi_tmp[7:0]};

          if (y0 >= IN_H-1)
            y0_clamped = IN_H-2;
          else
            y0_clamped = y0;

          // Coordenadas en X para cada lane
          for (i = 0; i < LANES; i = i + 1) begin
            xo_lane = xo_base + i;
            xi_tmp = (xo_lane * SCALE_DEN * 256) / SCALE_NUM; // Q8.8
            x0_lane[i]      = xi_tmp >> 8;
            dx_lane[i]      = {8'd0, xi_tmp[7:0]};

            if (x0_lane[i] >= IN_W-1)
              x0_lane_clmp[i] = IN_W-2;
            else
              x0_lane_clmp[i] = x0_lane[i];
          end
        end

        S_FETCH_PIXELS: begin
          // Leer vecinos por lane
          for (i = 0; i < LANES; i = i + 1) begin
            p00_lane[i] <= mem_in[y0_clamped    ][x0_lane_clmp[i]    ];
            p10_lane[i] <= mem_in[y0_clamped    ][x0_lane_clmp[i] + 1];
            p01_lane[i] <= mem_in[y0_clamped + 1][x0_lane_clmp[i]    ];
            p11_lane[i] <= mem_in[y0_clamped + 1][x0_lane_clmp[i] + 1];
          end
        end

        S_INTERP: begin
        end

        S_WRITE: begin
          // Escribir LANES pixeles de salida en la fila actual
          for (i = 0; i < LANES; i = i + 1) begin
            mem_out[yo][xo_base + i] <= p_out_lane[i];
          end
        end

        S_NEXT: begin
          if (xo_base + LANES >= OUT_W) begin
            xo_base <= 0;
            if (yo == OUT_H-1)
              yo <= yo;
            else
              yo <= yo + 1;
          end else begin
            xo_base <= xo_base + LANES;
          end
        end

        S_DONE: begin
          done <= 1'b1;
          busy <= 1'b0;
        end

        default: ;
      endcase
    end
  end

  always_comb begin
    next_state = state;
    case (state)
      S_IDLE:  next_state = start ? S_INIT : S_IDLE;
      S_INIT:  next_state = S_CALC_COORD;
      S_CALC_COORD:   next_state = S_FETCH_PIXELS;
      S_FETCH_PIXELS: next_state = S_INTERP;
      S_INTERP:       next_state = S_WRITE;
      S_WRITE:        next_state = S_NEXT;
      S_NEXT: begin
        if ((xo_base + LANES >= OUT_W) && (yo == OUT_H-1))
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
