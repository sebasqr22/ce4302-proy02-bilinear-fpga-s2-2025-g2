// tb_dsa_bilinear_top_advanced.sv
`timescale 1ns/1ps

module tb_dsa_bilinear_top_advanced;
  import fixed_pkg::*;

  // Parámetros (pequeños para simular rápido)
  localparam int IN_W      = 8;
  localparam int IN_H      = 8;
  localparam int SCALE_NUM = 1;
  localparam int SCALE_DEN = 2;
  localparam int LANES     = 4;

  localparam int OUT_W = (IN_W * SCALE_NUM) / SCALE_DEN;
  localparam int OUT_H = (IN_H * SCALE_NUM) / SCALE_DEN;

  // Direcciones del bus (deben calzar con dsa_bilinear_top)
  localparam [7:0] ADDR_CTRL   = 8'h00;
  localparam [7:0] ADDR_STATUS = 8'h04;
  localparam [7:0] ADDR_CYCLES = 8'h08;

  // --------------------------------------------------------------------------
  // Señales del DUT
  // --------------------------------------------------------------------------
  logic        clk;
  logic        rst_n;
  logic        bus_wr, bus_rd;
  logic [7:0]  bus_addr;
  logic [31:0] bus_wdata;
  logic [31:0] bus_rdata;
  logic        bus_ready;

  // DUT
  dsa_bilinear_top #(
    .IN_W      (IN_W),
    .IN_H      (IN_H),
    .SCALE_NUM (SCALE_NUM),
    .SCALE_DEN (SCALE_DEN),
    .LANES     (LANES)
  ) dut (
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
  // Clock & reset
  // --------------------------------------------------------------------------
  initial clk = 0;
  always #5 clk = ~clk;  // 100 MHz

  initial begin
    rst_n     = 0;
    bus_wr    = 0;
    bus_rd    = 0;
    bus_addr  = 0;
    bus_wdata = 0;
    #50;
    rst_n = 1;
  end

  // --------------------------------------------------------------------------
  // Tareas de bus: escritura y lectura
  // --------------------------------------------------------------------------
  task automatic bus_write(input [7:0] addr, input [31:0] data);
    begin
      @(posedge clk);
      bus_addr  <= addr;
      bus_wdata <= data;
      bus_wr    <= 1'b1;
      bus_rd    <= 1'b0;

      @(posedge clk);
      bus_wr    <= 1'b0;
      bus_addr  <= '0;
      bus_wdata <= '0;
      // bus_ready se enciende el mismo ciclo del write; aquí ya pasó
    end
  endtask

  task automatic bus_read(input [7:0] addr, output [31:0] data);
    begin
      @(posedge clk);
      bus_addr <= addr;
      bus_rd   <= 1'b1;
      bus_wr   <= 1'b0;

      @(posedge clk);
      bus_rd   <= 1'b0;
      // bus_rdata se escribió el ciclo anterior, aquí ya está estable
      data = bus_rdata;
      bus_addr <= '0;
    end
  endtask

  // Helpers para leer STATUS y CYCLES ya decodificados
  task automatic read_status(
    output bit mode_simd,
    output bit busy,
    output bit done
  );
    logic [31:0] r;
    begin
      bus_read(ADDR_STATUS, r);
      mode_simd = r[0];
      busy      = r[1];
      done      = r[2];
    end
  endtask

  task automatic read_cycles(
    output int unsigned cycles
  );
    logic [31:0] r;
    begin
      bus_read(ADDR_CYCLES, r);
      cycles = r;
    end
  endtask

  // --------------------------------------------------------------------------
  // Tareas para inicializar la imagen y para comparar salidas
  // --------------------------------------------------------------------------

  // Inicializa mem_in de ambos cores con un patrón conocido:
  //   pixel(y,x) = y*16 + x  (sube por filas)
  task automatic init_image_pattern1();
    int x, y;
    begin
      for (y = 0; y < IN_H; y++) begin
        for (x = 0; x < IN_W; x++) begin
          dut.u_seq.mem_in[y][x]  = pixel_t'(y*16 + x);
          dut.u_simd.mem_in[y][x] = pixel_t'(y*16 + x);
        end
      end
    end
  endtask

  // Inicializa con patrón pseudo-random (semilla fija para reproducibilidad)
  task automatic init_image_pattern2();
    int x, y;
    int seed;
    begin
      seed = 32'h1234_5678;
      for (y = 0; y < IN_H; y++) begin
        for (x = 0; x < IN_W; x++) begin
          seed = (seed * 1103515245 + 12345);
          dut.u_seq.mem_in[y][x]  = pixel_t'(seed[7:0]);
          dut.u_simd.mem_in[y][x] = pixel_t'(seed[7:0]);
        end
      end
    end
  endtask

  // Copia mem_out de secuencial a un arreglo "golden"
  pixel_t golden_seq [0:OUT_H-1][0:OUT_W-1];

  task automatic snapshot_seq_to_golden();
    int x, y;
    begin
      for (y = 0; y < OUT_H; y++) begin
        for (x = 0; x < OUT_W; x++) begin
          golden_seq[y][x] = dut.u_seq.mem_out[y][x];
        end
      end
    end
  endtask

  // Compara mem_out de SIMD contra golden_seq
  task automatic compare_simd_vs_golden(string tag);
    int x, y;
    int errors;
    begin
      errors = 0;
      for (y = 0; y < OUT_H; y++) begin
        for (x = 0; x < OUT_W; x++) begin
          if (dut.u_simd.mem_out[y][x] !== golden_seq[y][x]) begin
            $display("[%s] MISMATCH en (%0d,%0d): simd=%0d, golden=%0d",
                     tag, x, y,
                     dut.u_simd.mem_out[y][x], golden_seq[y][x]);
            errors++;
          end
        end
      end
      if (errors == 0)
        $display("[%s] OK: mem_out SIMD == golden_seq", tag);
      else begin
        $display("[%s] ERROR: %0d mismatches", tag, errors);
        $fatal(1, "[%s] Fallo de equivalencia SIMD vs secuencial", tag);
      end
    end
  endtask

  // --------------------------------------------------------------------------
  // Tarea para lanzar una corrida en modo continuo (sin stepping)
  //   mode_simd = 0 => secuencial
  //   mode_simd = 1 => SIMD
  // --------------------------------------------------------------------------
  task automatic run_continuous(
    input bit mode_simd,
    input string tag,
    output int unsigned cycles_out
  );
    bit   m, b, d;
    int unsigned guard;
    logic [31:0] ctrl_word;
    begin
      $display("\n=== %s: RUN CONTINUOUS (mode_simd=%0d) ===", tag, mode_simd);

      // CTRL[2]=0 => step_mode off
      // CTRL[1]=mode_simd
      // CTRL[0]=start_pulse
      ctrl_word = 32'd0;
      ctrl_word[1] = mode_simd;
      ctrl_word[2] = 1'b0;
      ctrl_word[0] = 1'b1;   // start
      bus_write(ADDR_CTRL, ctrl_word);

      // Esperar a que core_busy se ponga en 1 (opcional)
      guard = 0;
      repeat (1000) begin
        read_status(m,b,d);
        if (b)
          break;
        guard++;
      end

      // Ahora esperar hasta done=1
      guard = 0;
      repeat (100000) begin
        read_status(m,b,d);
        if (d) begin
          $display("[%s] DONE detectado (busy=%0b)", tag, b);
          break;
        end
        guard++;
        if (guard % 1000 == 0)
          $display("[%s] esperando DONE... guard=%0d", tag, guard);
      end

      if (!d) begin
        $fatal(1, "[%s] ERROR: no se alcanzó DONE en el tiempo esperado", tag);
      end

      read_cycles(cycles_out);
      $display("[%s] ciclos medidos = %0d", tag, cycles_out);
    end
  endtask

  // --------------------------------------------------------------------------
  // Tarea para correr en modo STEPPING
  //   mode_simd = 0 => secuencial
  //   mode_simd = 1 => SIMD
  //   max_steps: límite para evitar loops infinitos
  // --------------------------------------------------------------------------
  task automatic run_stepping(
    input bit mode_simd,
    input string tag,
    input int unsigned max_steps,
    output int unsigned steps_used,
    output int unsigned cycles_out
  );
    bit   m, b, d;
    logic [31:0] ctrl_word;
    int unsigned i;
    begin
      $display("\n=== %s: RUN STEPPING (mode_simd=%0d) ===", tag, mode_simd);

      // Configurar modo: CTRL[2]=1 => step_mode ON
      ctrl_word = 32'd0;
      ctrl_word[1] = mode_simd;
      ctrl_word[2] = 1'b1;  // step_mode
      ctrl_word[0] = 1'b1;  // start_pulse
      bus_write(ADDR_CTRL, ctrl_word);

      // Bucle de stepping: enviamos pulses en CTRL[3]
      steps_used = 0;
      for (i = 0; i < max_steps; i++) begin
        // Emite un pulso de step: CTRL[3]=1
        ctrl_word        = 32'd0;
        ctrl_word[1]     = mode_simd;
        ctrl_word[2]     = 1'b1;   // seguimos en modo step
        ctrl_word[3]     = 1'b1;   // step_pulse
        bus_write(ADDR_CTRL, ctrl_word);

        steps_used++;

        // Leer STATUS para ver si ya terminamos
        read_status(m,b,d);
        if (d) begin
          $display("[%s] DONE detectado en step %0d (busy=%0b)", tag, steps_used, b);
          break;
        end
      end

      if (!d) begin
        $fatal(1, "[%s] ERROR: no se alcanzó DONE en %0d steps", tag, max_steps);
      end

      read_cycles(cycles_out);
      $display("[%s] steps_used = %0d, cycles_counter = %0d",
               tag, steps_used, cycles_out);
    end
  endtask

  // --------------------------------------------------------------------------
  // SECUENCIA PRINCIPAL DE TESTS
  // --------------------------------------------------------------------------
  initial begin
    int unsigned cyc_seq, cyc_simd;
    int unsigned steps_seq, cyc_seq_step;
    int unsigned steps_simd, cyc_simd_step;

    // Esperar reset
    @(posedge rst_n);
    @(posedge clk);

    // ===================== TEST 1: patrón simple, continuo ===================
    $display("========== TEST 1: Patron 1, continuous mode ==========");
    init_image_pattern1();

    // Correr secuencial continuo
    run_continuous(1'b0, "T1_SEQ_CONT", cyc_seq);

    // Snapshot de salida secuencial
    snapshot_seq_to_golden();

    // Correr SIMD continuo
    run_continuous(1'b1, "T1_SIMD_CONT", cyc_simd);

    // Comparar mem_out SIMD vs golden_seq
    compare_simd_vs_golden("T1_COMPARE");

    if (cyc_simd >= cyc_seq) begin
      $display("[T1_SPEEDUP] WARNING: SIMD no fue mas rapido (seq=%0d, simd=%0d)",
               cyc_seq, cyc_simd);
    end else begin
      real speedup;
      speedup = real'(cyc_seq) / real'(cyc_simd);
      $display("[T1_SPEEDUP] speedup aproximado = %0f", speedup);
    end

    // ===================== TEST 2: patrón random, stepping ===================
    $display("\n========== TEST 2: Patron 2, stepping ==========");
    init_image_pattern2();

    // SEQ en stepping
    run_stepping(1'b0, "T2_SEQ_STEP", 100000, steps_seq, cyc_seq_step);
    snapshot_seq_to_golden();

    // SIMD en stepping
    run_stepping(1'b1, "T2_SIMD_STEP", 100000, steps_simd, cyc_simd_step);
    compare_simd_vs_golden("T2_COMPARE");

    // Verificar que el contador de ciclos sea consistente:
    if (cyc_seq_step == 0 || cyc_seq_step > steps_seq) begin
      $display("[T2_SEQ_STEP] WARNING: contador de ciclos raro (cycles=%0d, steps=%0d)",
               cyc_seq_step, steps_seq);
    end
    if (cyc_simd_step == 0 || cyc_simd_step > steps_simd) begin
      $display("[T2_SIMD_STEP] WARNING: contador de ciclos raro (cycles=%0d, steps=%0d)",
               cyc_simd_step, steps_simd);
    end

    // ===================== TEST 3: corridas back-to-back =====================
    $display("\n========== TEST 3: Back-to-back runs ==========");
    init_image_pattern1();

    // corrida 1: seq continuo
    run_continuous(1'b0, "T3_RUN1_SEQ", cyc_seq);
    snapshot_seq_to_golden();

    // corrida 2: simd continuo con misma imagen
    run_continuous(1'b1, "T3_RUN2_SIMD", cyc_simd);
    compare_simd_vs_golden("T3_RUN2_COMPARE");

    // corrida 3: seq stepping con imagen random
    init_image_pattern2();
    run_stepping(1'b0, "T3_RUN3_SEQ_STEP", 100000, steps_seq, cyc_seq_step);

    // corrida 4: simd stepping
    run_stepping(1'b1, "T3_RUN4_SIMD_STEP", 100000, steps_simd, cyc_simd_step);

    $display("\n========== TODOS LOS TESTS TERMINADOS ==========");
    $stop;
  end

endmodule
