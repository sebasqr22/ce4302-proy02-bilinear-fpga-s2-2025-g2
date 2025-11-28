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

  // Interfaz bus 
  input  logic        bus_wr,      // 1 ciclo: escribir registro
  input  logic        bus_rd,      // 1 ciclo: leer registro
  input  logic [7:0]  bus_addr,    // direccion 
  input  logic [31:0] bus_wdata,   // dato desde PC
  output logic [31:0] bus_rdata,   // dato hacia PC
  output logic        bus_ready    // 1 ciclo: operación completada
);

  localparam [7:0] ADDR_CTRL    = 8'h00; // escritura o lectura
  localparam [7:0] ADDR_STATUS  = 8'h04; // solo lectura
  localparam [7:0] ADDR_CYCLES  = 8'h08; // solo lectura


  logic cfg_mode_simd;  
  logic cfg_step_mode;   // tepping 

  logic start_pulse;     
  logic step_req;        

  logic run_mode_simd;   
  logic ce_core;
  logic start_seq, start_simd;
  logic busy_seq, done_seq;
  logic busy_simd, done_simd;

  logic core_busy, core_done;

  // Contador
  logic [31:0] cycles_counter;

  assign ce_core = (cfg_step_mode == 1'b0) ? 1'b1 : step_req;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cfg_mode_simd  <= 1'b0;
      cfg_step_mode  <= 1'b0;
      start_pulse    <= 1'b0;
      step_req       <= 1'b0;
      bus_rdata      <= 32'd0;
      bus_ready      <= 1'b0;
    end else begin
      start_pulse <= 1'b0;   
      bus_ready   <= 1'b0;

      if (!cfg_step_mode) begin
        step_req <= 1'b0;
      end
      else if (cfg_step_mode && ce_core) begin
        step_req <= 1'b0;
      end

      if (bus_wr) begin
        bus_ready <= 1'b1;
        unique case (bus_addr)
          ADDR_CTRL: begin
            cfg_mode_simd <= bus_wdata[1];
            cfg_step_mode <= bus_wdata[2];

            // lanzar corrida
            if (bus_wdata[0])
              start_pulse <= 1'b1;
				  
            if (bus_wdata[3])
              step_req <= 1'b1;   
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

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      run_mode_simd <= 1'b0;
    end else if (start_pulse) begin
      run_mode_simd <= cfg_mode_simd;
    end
  end

  assign start_seq  = start_pulse & ~cfg_mode_simd;
  assign start_simd = start_pulse &  cfg_mode_simd;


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
  
  assign core_busy = run_mode_simd ? busy_simd : busy_seq;
  assign core_done = run_mode_simd ? done_simd : done_seq;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cycles_counter <= 32'd0;
    end else begin
      if (start_pulse) begin
        cycles_counter <= 32'd0;
      end else if (core_busy) begin
        cycles_counter <= cycles_counter + 1;
      end
    end
  end

endmodule
