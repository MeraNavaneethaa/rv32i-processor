// ---------------------------------------------------------------------------
// rv32i_top.v : core + instruction memory + data memory
// ---------------------------------------------------------------------------
module rv32i_top #(
    parameter MEM_ADDR_BITS = 10      // 1024 words = 4 KiB each
)(
    input  wire        clk,
    input  wire        rst,
    output wire        halted,
    output wire        trap,
    output wire [31:0] pc_out,
    output wire [1:0]  state_out
);
    wire [31:0] imem_addr, imem_rdata;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    wire [3:0]  dmem_we;

    rv32i_core u_core (
        .clk       (clk),
        .rst       (rst),
        .imem_addr (imem_addr),
        .imem_rdata(imem_rdata),
        .dmem_addr (dmem_addr),
        .dmem_wdata(dmem_wdata),
        .dmem_we   (dmem_we),
        .dmem_rdata(dmem_rdata),
        .halted    (halted),
        .trap      (trap),
        .pc_out    (pc_out),
        .state_out (state_out)
    );

    imem #(.ADDR_BITS(MEM_ADDR_BITS)) u_imem (
        .addr (imem_addr),
        .rdata(imem_rdata)
    );

    dmem #(.ADDR_BITS(MEM_ADDR_BITS)) u_dmem (
        .clk  (clk),
        .addr (dmem_addr),
        .wdata(dmem_wdata),
        .we   (dmem_we),
        .rdata(dmem_rdata)
    );
endmodule
