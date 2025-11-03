`timescale 10ns/10ns
`include "gol.sv"

module gol_tb;

    logic clk = 0;
    logic _48b, _45a;

    top u0 (
        .clk            (clk), 
        .SW             (SW), 
        ._48b           (_48b), 
        ._45a           (_45a)
    );

    initial begin
        $dumpfile("gol.vcd");
        $dumpvars(0, gol_tb);
        #250_000
        $finish;
    end

    always begin
        #4
        clk = ~clk;
    end

endmodule
