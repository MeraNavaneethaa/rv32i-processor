// ---------------------------------------------------------------------------
// memories.v : simple Harvard-style instruction and data memories
//   imem : word-addressed ROM-like array, asynchronous read (loaded by testbench)
//   dmem : byte-writable RAM, asynchronous read, synchronous write
// Both are 1024 words (4 KiB) by default; addresses wrap on ADDR_BITS.
// ---------------------------------------------------------------------------
module imem #(
    parameter ADDR_BITS = 10
)(
    input  wire [31:0] addr,
    output wire [31:0] rdata
);
    reg [31:0] mem [0:(1<<ADDR_BITS)-1];
    integer i;

    // Unprogrammed locations read as 0x00000000, which is an illegal
    // instruction -> running off the end of a program traps cleanly.
    initial begin
        for (i = 0; i < (1<<ADDR_BITS); i = i + 1) mem[i] = 32'h0000_0000;
    end

    assign rdata = mem[addr[ADDR_BITS+1:2]];
endmodule


module dmem #(
    parameter ADDR_BITS = 10
)(
    input  wire        clk,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    input  wire [3:0]  we,       // per-byte write enables
    output wire [31:0] rdata
);
    reg [31:0] mem [0:(1<<ADDR_BITS)-1];
    reg [31:0] w;
    integer i;

    initial begin
        for (i = 0; i < (1<<ADDR_BITS); i = i + 1) mem[i] = 32'h0000_0000;
    end

    assign rdata = mem[addr[ADDR_BITS+1:2]];

    always @(posedge clk) begin
        if (|we) begin
            w = mem[addr[ADDR_BITS+1:2]];
            if (we[0]) w[7:0]   = wdata[7:0];
            if (we[1]) w[15:8]  = wdata[15:8];
            if (we[2]) w[23:16] = wdata[23:16];
            if (we[3]) w[31:24] = wdata[31:24];
            mem[addr[ADDR_BITS+1:2]] <= w;
        end
    end
endmodule
