`timescale 1ns/1ps

// MBOX V2: self-checking, simulator-portable regression.
// Keep this file OUTSIDE the synthesis src directory.
// Architecture index: 0 = RCA, 1 = block CLA, 2 = Kogge-Stone.
// No class/covergroup/UVM dependencies; procedural weighted constraints
// and explicit coverage counters are used for Icarus compatibility.
module tb_mbox_ppa_v2;
  localparam integer TAGW = 5;
  localparam integer EDGE_COUNT = 12;
  localparam integer ARCH_COUNT = 3;

  logic clk = 1'b0;
  logic rst_n = 1'b1;
  logic [31:0] rs1 = 0, rs2 = 0;
  logic [1:0] funct3 = 0;
  logic valid_in = 0;
  logic [TAGW-1:0] rd_tag_in = 0;

  wire [31:0] result [0:ARCH_COUNT-1];
  wire valid_out [0:ARCH_COUNT-1];
  wire [TAGW-1:0] rd_tag_out [0:ARCH_COUNT-1];
  wire [2:0] pend_valid [0:ARCH_COUNT-1];
  wire [3*TAGW-1:0] pend_rd_flat [0:ARCH_COUNT-1];

  generate
    for (genvar a = 0; a < ARCH_COUNT; a = a + 1) begin : g_dut
      mbox_top #(.TAGW(TAGW), .ADDER_ARCH(a)) dut (
        .clk(clk), .rst_n(rst_n),
        .rs1(rs1), .rs2(rs2), .funct3(funct3),
        .valid_in(valid_in), .rd_tag_in(rd_tag_in),
        .result(result[a]), .valid_out(valid_out[a]),
        .rd_tag_out(rd_tag_out[a]), .pend_valid(pend_valid[a]),
        .pend_rd_flat(pend_rd_flat[a])
      );
    end
  endgenerate

  always #5 clk = ~clk;

  // Scoreboard slots correspond to r12, r23, r34, in that order.
  // Inputs accepted at edge N appear in slot 0 immediately after N,
  // slot 1 after N+1, and as a valid result after N+2.
  // Stage 4 is combinational, with no internal WB capture register.
  logic [2:0] exp_valid = 3'b000;
  logic [TAGW-1:0] exp_tag [0:2];
  logic [31:0] exp_result [0:2];
  logic [31:0] exp_a [0:2], exp_b [0:2];
  logic [1:0] exp_op [0:2];
  integer exp_id [0:2];

  integer cycles = 0;
  integer accepted = 0;
  integer observed = 0;
  integer flushed = 0;
  integer reset_count = 0;
  integer bubble_count = 0;
  integer random_accepted = 0;
  integer random_bubbles = 0;
  integer operation_count [0:3];
  integer random_op_count [0:3];
  logic [31:0] tag_seen = 0;
  logic [7:0] pending_masks_seen = 0;

  logic [31:0] edge_value [0:EDGE_COUNT-1];
  logic [31:0] rng_state;
  integer seed = 12345;
  integer num_random = 10000;
  integer i, j, op, m;
  integer observed_before_random;
  logic [31:0] random_a, random_b, temp;
  logic [1:0] random_f3;
  logic [TAGW-1:0] random_tag;

  // Independent arithmetic reference (not a Booth/CSA implementation).
  // Extend both operands explicitly to signed 64 bits. Zero extension
  // for unsigned operands preserves the intended sign. Even MULHU's
  // largest product fits in 64 bits as a bit pattern (modulo 2^64).
  function automatic logic [31:0] reference_result(
    input logic [31:0] a, b,
    input logic [1:0] f3
  );
    logic signed [63:0] aa, bb;
    logic signed [63:0] product;
    begin
      aa = (f3 == 2'b11) ? $signed({32'b0,a}) : $signed({{32{a[31]}},a});
      bb = f3[1] ? $signed({32'b0,b}) : $signed({{32{b[31]}},b});
      product = aa * bb;
      reference_result = (f3 == 2'b00) ? product[31:0] : product[63:32];
    end
  endfunction

  function automatic string arch_name(input integer a);
    case (a)
      0: arch_name = "RCA";
      1: arch_name = "CLA";
      2: arch_name = "KSA";
      default: arch_name = "UNKNOWN";
    endcase
  endfunction

  // Explicit seedable PRNG to make the stimulus reproducible across tools.
  // This is a procedural constrained-random generator, not a solver.
  function automatic logic [31:0] next_random();
    logic [31:0] x;
    begin
      x = rng_state;
      x = x ^ (x << 13);
      x = x ^ (x >> 17);
      x = x ^ (x << 5);
      rng_state = x;
      next_random = x;
    end
  endfunction

  // Weight operand generation toward important classes:
  // 50% unrestricted, 20% directed boundaries, 10% single bit,
  // 10% small positive, 10% small negative.
  function automatic logic [31:0] weighted_operand();
    logic [31:0] sel, r;
    begin
      sel = next_random();
      r = next_random();
      case (sel % 10)
        0,1,2,3,4: weighted_operand = r;
        5,6: weighted_operand = edge_value[r % EDGE_COUNT];
        7: weighted_operand = 32'h1 << r[4:0];
        8: weighted_operand = {24'b0,r[7:0]};
        9: weighted_operand = 32'hffffffff - {24'b0,r[7:0]};
        default: weighted_operand = r;
      endcase
    end
  endfunction

  // Check every valid flag every cycle, including bubbles.
  // Datapath and tag registers are intentionally not reset in the RTL;
  // compare result/tag only when the corresponding valid flag is high.
  task automatic check_outputs;
    integer a, slot;
    begin
      for (a = 0; a < ARCH_COUNT; a = a + 1) begin
        if (valid_out[a] !== exp_valid[2])
          $fatal(1, "[%s] cycle=%0d valid_out expected=%b actual=%b",
                 arch_name(a), cycles, exp_valid[2], valid_out[a]);

        if (pend_valid[a] !== exp_valid)
          $fatal(1, "[%s] cycle=%0d pend_valid expected=%b actual=%b",
                 arch_name(a), cycles, exp_valid, pend_valid[a]);

        for (slot = 0; slot < 3; slot = slot + 1) begin
          if (exp_valid[slot]) begin
            if (pend_rd_flat[a][slot*TAGW +: TAGW] !== exp_tag[slot])
              $fatal(1, "[%s] cycle=%0d txn=%0d pending slot=%0d expected tag=%0d actual=%0d",
                     arch_name(a), cycles, exp_id[slot], slot, exp_tag[slot],
                     pend_rd_flat[a][slot*TAGW +: TAGW]);
          end
        end

        if (exp_valid[2]) begin
          if (rd_tag_out[a] !== exp_tag[2])
            $fatal(1, "[%s] cycle=%0d txn=%0d expected tag=%0d actual=%0d",
                   arch_name(a), cycles, exp_id[2], exp_tag[2], rd_tag_out[a]);

          if (result[a] !== exp_result[2])
            $fatal(1, "[%s] cycle=%0d txn=%0d op=%b A=%h B=%h expected=%h actual=%h",
                   arch_name(a), cycles, exp_id[2], exp_op[2],
                   exp_a[2], exp_b[2], exp_result[2], result[a]);
        end
      end
      // Only record a coverage hit after all three DUTs pass their checks.
      pending_masks_seen[exp_valid] = 1'b1;
    end
  endtask

  // One complete transaction opportunity: drive away from sampling edge,
  // update reference pipeline at posedge, then check after NBA settlement.
  task automatic drive_cycle(
    input logic v,
    input logic [31:0] a, b,
    input logic [1:0] f3,
    input logic [TAGW-1:0] tag
  );
    integer slot;
    begin
      @(negedge clk);
      rs1 = a; rs2 = b; funct3 = f3;
      valid_in = v; rd_tag_in = tag;
      @(posedge clk);
      cycles = cycles + 1;

      for (slot = 2; slot > 0; slot = slot - 1) begin
        exp_valid[slot] = exp_valid[slot-1];
        exp_tag[slot] = exp_tag[slot-1];
        exp_result[slot] = exp_result[slot-1];
        exp_a[slot] = exp_a[slot-1];
        exp_b[slot] = exp_b[slot-1];
        exp_op[slot] = exp_op[slot-1];
        exp_id[slot] = exp_id[slot-1];
      end

      exp_valid[0] = v;
      exp_tag[0] = tag;
      exp_result[0] = reference_result(a,b,f3);
      exp_a[0] = a; exp_b[0] = b; exp_op[0] = f3;
      if (v) begin
        accepted = accepted + 1;
        exp_id[0] = accepted;
      end else begin
        bubble_count = bubble_count + 1;
        exp_id[0] = 0;
      end

      #1;
      check_outputs();
      if (exp_valid[2]) begin
        observed = observed + 1;
        operation_count[exp_op[2]] = operation_count[exp_op[2]] + 1;
        tag_seen[exp_tag[2]] = 1'b1;
      end
    end
  endtask

  task automatic drain;
    begin
      repeat (3) drive_cycle(1'b0, 0, 0, 0, 0);
      if (exp_valid !== 3'b000) $fatal(1, "Scoreboard failed to drain");
    end
  endtask

  // Assert reset between clock edges and check it before the next posedge.
  // Slot 2 has already been compared at the preceding edge; only slots
  // 0 and 1 represent accepted transactions not yet observed at output.
  task automatic reset_pipeline;
    integer slot;
    begin
      @(negedge clk);
      for (slot = 0; slot < 2; slot = slot + 1)
        if (exp_valid[slot]) flushed = flushed + 1;
      exp_valid = 3'b000;
      for (slot = 0; slot < 3; slot = slot + 1) begin
        exp_tag[slot] = 0; exp_result[slot] = 0;
        exp_a[slot] = 0; exp_b[slot] = 0;
        exp_op[slot] = 0; exp_id[slot] = 0;
      end
      reset_count = reset_count + 1;
      rst_n = 1'b0;
      // An asserted request during reset must NOT produce a valid result.
      valid_in = 1'b1;
      rs1 = 32'hdeadbeef; rs2 = 32'hffffffff;
      funct3 = 2'b11; rd_tag_in = 5'd31;
      #1;
      check_outputs();
      repeat (2) begin
        @(posedge clk);
        cycles = cycles + 1;
        #1;
        check_outputs();
      end
      valid_in = 1'b0;
      rst_n = 1'b1; // deassert away from posedge
    end
  endtask

  // Independent watchdog; normal sim runtime scales with +NUM_RANDOM.
  initial begin
    #1;
    #(20 * (num_random * 8 + 5000));
    $fatal(1, "Watchdog timeout");
  end

  initial begin
    if ($value$plusargs("SEED=%d", seed)) begin end
    if ($value$plusargs("NUM_RANDOM=%d", num_random)) begin end
    if (seed == 0 || num_random < 1 || num_random > 1000000)
      $fatal(1, "Use nonzero +SEED and +NUM_RANDOM between 1 and 1000000");
    rng_state = seed;
    for (i = 0; i < 4; i = i + 1) begin
      operation_count[i] = 0;
      random_op_count[i] = 0;
    end
    edge_value[0]  = 32'h00000000;
    edge_value[1]  = 32'h00000001;
    edge_value[2]  = 32'h00000002;
    edge_value[3]  = 32'hffffffff;
    edge_value[4]  = 32'hfffffffe;
    edge_value[5]  = 32'h80000000;
    edge_value[6]  = 32'h7fffffff;
    edge_value[7]  = 32'h80000001;
    edge_value[8]  = 32'haaaaaaaa;
    edge_value[9]  = 32'h55555555;
    edge_value[10] = 32'h00010000;
    edge_value[11] = 32'hffff0000;

    if ($test$plusargs("VCD")) begin
      $dumpfile("mbox_ppa_v2.vcd");
      $dumpvars(1, tb_mbox_ppa_v2); // top-level debug trace, not gate power annotation
    end
    $display("MBOX V2 regression: seed=%0d random transactions=%0d", seed, num_random);

    // Phase A: startup reset and clean bubbles.
    reset_pipeline();
    drain();

    // Phase B: all 12 x 12 boundary operand pairs x four operations.
    // Continuous valid input also checks one-result-per-cycle throughput.
    for (op = 0; op < 4; op = op + 1)
      for (i = 0; i < EDGE_COUNT; i = i + 1)
        for (j = 0; j < EDGE_COUNT; j = j + 1)
          drive_cycle(1'b1, edge_value[i], edge_value[j], op[1:0],
                      accepted[TAGW-1:0]);
    drain();
    $display("Directed boundary phase complete: %0d observed results", observed);

    // Phase C: explicitly visit all eight in-flight valid masks.
    // Feed the oldest bit first so the final expected mask equals m[2:0].
    for (m = 0; m < 8; m = m + 1) begin
      drive_cycle(m[2], 32'h7fffffff, 32'hffffffff, 2'b01, 5'd3);
      drive_cycle(m[1], 32'h80000000, 32'hffffffff, 2'b10, 5'd17);
      drive_cycle(m[0], 32'hffffffff, 32'hffffffff, 2'b11, 5'd29);
    end
    drain();

    // Phase D: asynchronous mid-pipeline reset while all slots are valid.
    drive_cycle(1, 32'd8, 32'd9, 2'b00, 5'd4);
    drive_cycle(1, 32'hffffffff, 32'd7, 2'b01, 5'd12);
    drive_cycle(1, 32'h80000000, 32'hffffffff, 2'b10, 5'd25);
    if (exp_valid !== 3'b111) $fatal(1, "Reset scenario not fully occupied");
    reset_pipeline();
    drain();
    if (flushed != 2) $fatal(1, "Expected two not-yet-observed transactions to flush");

    // Phase E: exactly NUM_RANDOM valid transactions, plus random bubbles.
    // Random input toggling continues during bubbles to stress valid alignment.
    observed_before_random = observed;
    while (random_accepted < num_random) begin
      random_a = weighted_operand();
      random_b = weighted_operand();
      temp = next_random(); random_f3 = temp[1:0];
      temp = next_random(); random_tag = temp[TAGW-1:0];
      temp = next_random();
      if ((temp % 5) == 0) begin
        drive_cycle(1'b0, random_a, random_b, random_f3, random_tag);
        random_bubbles = random_bubbles + 1;
      end else begin
        drive_cycle(1'b1, random_a, random_b, random_f3, random_tag);
        random_accepted = random_accepted + 1;
        random_op_count[random_f3] = random_op_count[random_f3] + 1;
        if ((random_accepted % 1000) == 0)
          $display("Random progress: %0d / %0d", random_accepted, num_random);
      end
    end
    drain();

    // Accounting, explicit functional coverage and final status.
    if (observed - observed_before_random != num_random)
      $fatal(1, "Random result count mismatch");
    if (accepted != observed + flushed)
      $fatal(1, "Accounting mismatch: accepted=%0d observed=%0d flushed=%0d",
             accepted, observed, flushed);
    if (pending_masks_seen !== 8'hff) $fatal(1, "Pending-mask coverage incomplete");
    if (tag_seen !== 32'hffffffff) $fatal(1, "Destination-tag coverage incomplete");
    for (i = 0; i < 4; i = i + 1)
      if (operation_count[i] == 0) $fatal(1, "Operation coverage incomplete: %0d", i);

    $display("==========================================================");
    $display("PASS: RCA, CLA and KSA matched the independent reference");
    $display("Clock cycles checked         : %0d", cycles);
    $display("Accepted valid transactions  : %0d", accepted);
    $display("Observed valid results       : %0d per architecture", observed);
    $display("Flushed before output        : %0d", flushed);
    $display("Arithmetic result comparisons: %0d", ARCH_COUNT*observed);
    $display("Random valid transactions    : %0d", random_accepted);
    $display("Random bubbles               : %0d", random_bubbles);
    $display("All driven bubbles           : %0d", bubble_count);
    $display("Reset assertions             : %0d", reset_count);
    $display("MUL    observed=%0d random=%0d", operation_count[0], random_op_count[0]);
    $display("MULH   observed=%0d random=%0d", operation_count[1], random_op_count[1]);
    $display("MULHSU observed=%0d random=%0d", operation_count[2], random_op_count[2]);
    $display("MULHU  observed=%0d random=%0d", operation_count[3], random_op_count[3]);
    $display("Operation coverage           : 4/4");
    $display("Destination-tag coverage     : 32/32");
    $display("Pending-valid mask coverage  : 8/8");
    $display("==========================================================");
    $finish;
  end
endmodule
