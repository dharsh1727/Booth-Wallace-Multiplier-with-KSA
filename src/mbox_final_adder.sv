// Selectable final carry-propagate adder for MBOX.
// ARCH: 0=RCA, 1=existing block CLA, 2=Kogge-Stone.
module mbox_final_adder #(
  parameter integer WIDTH = 68,
  parameter integer ARCH  = 1
) (
  input  logic [WIDTH-1:0] a,
  input  logic [WIDTH-1:0] b,
  output logic [WIDTH-1:0] sum,
  output logic             cout
);

  generate
    if (ARCH == 0) begin : gen_rca
      logic [WIDTH:0] c;
      assign c[0] = 1'b0;
      for (genvar i = 0; i < WIDTH; i = i + 1) begin : bit_slice
        assign sum[i] = a[i] ^ b[i] ^ c[i];
        assign c[i+1] = (a[i] & b[i]) | ((a[i] ^ b[i]) & c[i]);
      end
      assign cout = c[WIDTH];
    end
    else if (ARCH == 1) begin : gen_cla
      mbox_cla_adder #(.WIDTH(WIDTH)) u_cla (
        .a(a), .b(b), .sum(sum), .cout(cout)
      );
    end
    else if (ARCH == 2) begin : gen_ksa
      localparam integer LEVELS = $clog2(WIDTH);
      logic [WIDTH-1:0] p [0:LEVELS];
      logic [WIDTH-1:0] g [0:LEVELS];
      logic [WIDTH:0] c;

      assign p[0] = a ^ b;
      assign g[0] = a & b;

      for (genvar s = 0; s < LEVELS; s = s + 1) begin : prefix_level
        for (genvar j = 0; j < WIDTH; j = j + 1) begin : prefix_bit
          if (j >= (1 << s)) begin : combine
            assign g[s+1][j] = g[s][j] |
                                 (p[s][j] & g[s][j-(1 << s)]);
            assign p[s+1][j] = p[s][j] & p[s][j-(1 << s)];
          end
          else begin : pass_through
            assign g[s+1][j] = g[s][j];
            assign p[s+1][j] = p[s][j];
          end
        end
      end

      assign c[0] = 1'b0;
      for (genvar k = 0; k < WIDTH; k = k + 1) begin : sum_bit
        assign c[k+1] = g[LEVELS][k];
        assign sum[k] = p[0][k] ^ c[k];
      end
      assign cout = c[WIDTH];
    end
    else begin : gen_invalid_arch
      assign sum = {WIDTH{1'bx}};
      assign cout = 1'bx;
    end
  endgenerate
endmodule
