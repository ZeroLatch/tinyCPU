// ------------------------------------------------------------
// TinyTapeout-friendly 8-bit Tiny CPU (Minimal RISC-like)
// ISA: NOP, LDI, LDA, STA, ADD, JMP, BEQ, BNE
// Program ROM: 32 x 8  (5-bit PC)
// Data RAM:    32 x 8  (addresses 0..31)
//   - addr 30: memory-mapped input  (io_in)
//   - addr 31: memory-mapped output (io_out)
// ------------------------------------------------------------
module tiny_cpu_top (
    input  wire        clk,
    input  wire        reset_n,   // active-low reset
    input  wire [7:0]  io_in,     // memory-mapped input at RAM[30]
    output reg  [7:0]  io_out     // memory-mapped output at RAM[31]
);

    // ------------------------
    // CPU core state
    // ------------------------
    reg [7:0]  A;                 // Accumulator
    reg        Z;                 // Zero flag
    reg [4:0]  PC;                // Program counter (0..31)
    reg [7:0]  IR;                // Instruction register

    // Simple two-stage FSM
    localparam S_FETCH = 1'b0;
    localparam S_EXEC  = 1'b1;
    reg        state;

    // Data RAM (31 locations actually used; 30/31 are MMIO)
    reg [7:0] RAM [0:29];

    // Decode helpers
    wire [2:0] opcode = IR[7:5];
    wire [4:0] imm5   = IR[4:0];

    // ROM read (combinational)
    wire [7:0] rom_dout;
    tiny_cpu_rom u_rom (
        .addr(PC),
        .data(rom_dout)
    );

    // Safe read helper for RAM/IO (combinational)
    wire [7:0] mem_read_data =
        (imm5 == 5'd30) ? io_in      :   // MMIO IN
        (imm5 == 5'd31) ? io_out     :   // Read-back last OUT value (optional)
                           RAM[imm5];     // Regular RAM

    // ------------------------
    // Reset & main FSM
    // ------------------------
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            A      <= 8'd0;
            Z      <= 1'b0;
            PC     <= 5'd0;
            IR     <= 8'h00;
            io_out <= 8'd0;
            state  <= S_FETCH;
            // Optionally clear RAM
            // synthesis translate_off
            integer i;
            for (i = 0; i < 30; i = i + 1) RAM[i] <= 8'd0;
            // synthesis translate_on
        end else begin
            case (state)
                // ------------------
                // FETCH: IR <- ROM[PC]; PC <- PC + 1
                // ------------------
                S_FETCH: begin
                    IR    <= rom_dout;
                    PC    <= PC + 5'd1;
                    state <= S_EXEC;
                end

                // ------------------
                // EXEC: execute IR; handle branches/jumps
                // ------------------
                S_EXEC: begin
                    case (opcode)
                        3'b000: begin
                            // NOP
                        end
                        3'b001: begin
                            // LDI imm5 (zero-extend to 8-bit)
                            A <= {3'b000, imm5};
                        end
                        3'b010: begin
                            // LDA addr
                            A <= mem_read_data;
                        end
                        3'b011: begin
                            // STA addr
                            if (imm5 == 5'd31) begin
                                io_out <= A;          // MMIO OUT
                            end else if (imm5 < 5'd30) begin
                                RAM[imm5] <= A;       // normal RAM
                            end
                        end
                        3'b100: begin
                            // ADD addr -> A, update Z
                            { /* carry ignored */ } ;
                            A <= A + mem_read_data;
                        end
                        3'b101: begin
                            // JMP addr
                            PC <= imm5;
                        end
                        3'b110: begin
                            // BEQ addr (if Z == 1)
                            if (Z) PC <= imm5;
                        end
                        3'b111: begin
                            // BNE addr (if Z == 0)
                            if (!Z) PC <= imm5;
                        end
                    endcase

                    // Update Zero flag after operations that write A
                    // We conservatively update Z whenever opcode potentially writes A.
                    if (opcode == 3'b001 || opcode == 3'b010 || opcode == 3'b100) begin
                        // Next-cycle A value is not yet visible, so compute combinationally:
                        // For LDI: nextA = {3'b000, imm5}
                        // For LDA: nextA = mem_read_data
                        // For ADD: nextA = A + mem_read_data
                        // Use a small mux:
                        case (opcode)
                            3'b001: Z <= ({3'b000, imm5} == 8'd0);
                            3'b010: Z <= (mem_read_data == 8'd0);
                            3'b100: Z <= ((A + mem_read_data) == 8'd0);
                            default: Z <= Z; // not used
                        endcase
                    end

                    state <= S_FETCH;
                end
            endcase
        end
    end

endmodule

// ------------------------------------------------------------
// 32 x 8 Program ROM
// Fill with your program. Default program below:
// Demo: count up and write to io_out at RAM[31], with simple loop.
// ------------------------------------------------------------
module tiny_cpu_rom (
    input  wire [4:0] addr,
    output reg  [7:0] data
);
    // Opcodes
    localparam NOP = 3'b000;
    localparam LDI = 3'b001;
    localparam LDA = 3'b010;
    localparam STA = 3'b011;
    localparam ADD = 3'b100;
    localparam JMP = 3'b101;
    localparam BEQ = 3'b110;
    localparam BNE = 3'b111;

    // Helper to build instruction
    function [7:0] I;
        input [2:0] op;
        input [4:0] imm5;
        begin
            I = {op, imm5};
        end
    endfunction

    // Addresses we’ll use in RAM:
    // 28: delay counter (low)
    // 29: constant 1
    // 31: MMIO OUT (io_out)

    always @* begin
        case (addr)
            // --- Init ---
            5'd0:  data = I(LDI, 5'd0);     // A = 0
            5'd1:  data = I(STA, 5'd28);    // RAM[28] = 0 (delay counter)
            5'd2:  data = I(LDI, 5'd1);     // A = 1
            5'd3:  data = I(STA, 5'd29);    // RAM[29] = 1 (constant)
            5'd4:  data = I(LDI, 5'd0);     // A = 0 (start output value)

            // --- Main loop: increment A, write to OUT, do a small delay ---
            5'd5:  data = I(STA, 5'd31);    // OUT = A
            5'd6:  data = I(ADD, 5'd29);    // A = A + RAM[29]  (A++)
            5'd7:  data = I(STA, 5'd31);    // OUT = A (optional: show increment immediately)

            // Small software delay using RAM[28] as down-counter (wrap at 0)
            5'd8:  data = I(LDA, 5'd28);    // A = RAM[28]
            5'd9:  data = I(ADD, 5'd29);    // A = A + 1
            5'd10: data = I(STA, 5'd28);    // RAM[28] = A
            // Branch until A == 0 (after overflow from 255 to 0)
            5'd11: data = I(BNE, 5'd8);     // if A != 0, loop delay

            // Jump back to increment/output loop
            5'd12: data = I(JMP, 5'd5);

            // Fill the rest with NOPs
            default: data = I(NOP, 5'd0);
        endcase
    end
endmodule
