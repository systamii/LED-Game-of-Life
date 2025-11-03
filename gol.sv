// =============================================
// File: game.sv (lean, synchronized Game of Life)
// - No framebuffer; GRB bytes generated on-the-fly
// - One-cell-per-clock Life engine
// - R/G/B advance together each tick (no flicker)
// - Single down-counter cadence for "crawl" speed
// - Seeds once and starts immediately (no reset pin)
// =============================================

`include "controller.sv"
`include "ws2812.sv"

module top(
    input logic clk,
    output logic _48b,
    output logic _45a
);
    // === 8x8 bitboards per color ===
    logic [63:0] r_state = '0, g_state = '0, b_state = '0;

    // WS2812 / scanout handshake
    logic        load_sreg, transmit_pixel;
    logic [5:0]  pixel;   // 0..63 = y*8 + x
    logic [4:0]  frame;

    // Shapes
    function automatic [63:0] red_glider; begin
        red_glider = 64'b0;
        red_glider[0*8+1] = 1;
        red_glider[1*8+2] = 1;
        red_glider[2*8+0] = 1;
        red_glider[2*8+1] = 1;
        red_glider[2*8+2] = 1;
    end endfunction

    function automatic [63:0] green_blinker; begin
        green_blinker = 64'b0;
        green_blinker[3*8+4] = 1;
        green_blinker[4*8+4] = 1;
        green_blinker[5*8+4] = 1;
    end endfunction

    function automatic [63:0] blue_square;  begin
        blue_square = 64'b0;
        blue_square[3*8+6] = 1; blue_square[3*8+7] = 1;
        blue_square[4*8+6] = 1; blue_square[4*8+7] = 1;
    end endfunction

    // === Small helpers ===
    function automatic integer wrap8(input integer v); wrap8 = (v + 8) & 7; endfunction
    function automatic logic get_cell(input [63:0] bb, input integer x, input integer y);
        get_cell = bb[y*8 + x];
    endfunction

    // Neighbor offsets: 0..7 (clockwise, starting NW)
    function automatic integer nb_dx(input logic [2:0] i);
        case (i)
          3'd0,3'd3,3'd5: nb_dx = -1;
          3'd2,3'd4,3'd7: nb_dx =  1;
          default:         nb_dx =  0;
        endcase
    endfunction
    function automatic integer nb_dy(input logic [2:0] i);
        case (i)
          3'd0,3'd1,3'd2: nb_dy = -1;
          3'd5,3'd6,3'd7: nb_dy =  1;
          default:         nb_dy =  0;
        endcase
    endfunction

    // === Life engine (one cell per clock) ===
    typedef enum logic [1:0] {S_IDLE, S_ACCUM, S_WRITE} life_t;
    life_t st_q = S_IDLE, st_d;

    logic [63:0] r_next_q = '0, r_next_d;
    logic [63:0] g_next_q = '0, g_next_d;
    logic [63:0] b_next_q = '0, b_next_d;
    logic [5:0]  idx_q = '0, idx_d;
    logic [2:0]  n_q   = '0, n_d;
    logic [3:0]  r_sum_q = '0, r_sum_d;
    logic [3:0]  g_sum_q = '0, g_sum_d;
    logic [3:0]  b_sum_q = '0, b_sum_d;

    // === Global cadence (down-counter) ===
    localparam int STEP_LOG2 = 18;                // speed knob (smaller=faster)
    localparam int CNTW      = (STEP_LOG2<1)?1:STEP_LOG2;
    logic [CNTW-1:0] step_cnt_q = {CNTW{1'b1}};
    wire             tick = (step_cnt_q == {CNTW{1'b0}});

    // Seed-once flag (no external reset required)
    logic seeded_q = 1'b0;

    // --- Combinational next-state ---
    always @* begin
        // local temps (declare at top, assign later)
        integer x, y, nx, ny;
        logic   r_alive, g_alive, b_alive;

        // defaults
        st_d     = st_q;
        idx_d    = idx_q;
        n_d      = n_q;
        r_sum_d  = r_sum_q;
        g_sum_d  = g_sum_q;
        b_sum_d  = b_sum_q;
        r_next_d = r_next_q;
        g_next_d = g_next_q;
        b_next_d = b_next_q;

        case (st_q)
          S_IDLE: begin
              if (tick && seeded_q) begin
                  // start a full-board sweep
                  idx_d    = 6'd0;
                  n_d      = 3'd0;
                  r_sum_d  = 4'd0; g_sum_d = 4'd0; b_sum_d = 4'd0;
                  r_next_d = 64'b0; g_next_d = 64'b0; b_next_d = 64'b0;
                  st_d     = S_ACCUM;
              end
          end

          S_ACCUM: begin
              x  = idx_q[2:0];
              y  = idx_q[5:3];
              nx = wrap8(x + nb_dx(n_q));
              ny = wrap8(y + nb_dy(n_q));

              r_sum_d = r_sum_q + get_cell(r_state, nx, ny);
              g_sum_d = g_sum_q + get_cell(g_state, nx, ny);
              b_sum_d = b_sum_q + get_cell(b_state, nx, ny);

              if (n_q == 3'd7) st_d = S_WRITE;
              else             n_d  = n_q + 3'd1;
          end

          S_WRITE: begin
              r_alive = get_cell(r_state, idx_q[2:0], idx_q[5:3]);
              g_alive = get_cell(g_state, idx_q[2:0], idx_q[5:3]);
              b_alive = get_cell(b_state, idx_q[2:0], idx_q[5:3]);

              r_next_d = r_next_q; r_next_d[idx_q] =
                                 (r_alive ? ((r_sum_q==4'd2)||(r_sum_q==4'd3)) : (r_sum_q==4'd3));
              g_next_d = g_next_q; g_next_d[idx_q] =
                                 (g_alive ? ((g_sum_q==4'd2)||(g_sum_q==4'd3)) : (g_sum_q==4'd3));
              b_next_d = b_next_q; b_next_d[idx_q] =
                                 (b_alive ? ((b_sum_q==4'd2)||(b_sum_q==4'd3)) : (b_sum_q==4'd3));

              if (idx_q == 6'd63) begin
                  st_d = S_IDLE; // commit happens in sequential block
              end else begin
                  idx_d   = idx_q + 6'd1;
                  n_d     = 3'd0;
                  r_sum_d = 4'd0; g_sum_d = 4'd0; b_sum_d = 4'd0;
                  st_d    = S_ACCUM;
              end
          end
        endcase
    end

    // --- Sequential ---
    always_ff @(posedge clk) begin
        // seed once immediately at power-up
        if (!seeded_q) begin
            r_state    <= red_glider();
            g_state    <= green_blinker();
            b_state    <= blue_square();
            // cause the very next cycle to produce a tick
            step_cnt_q <= {CNTW{1'b0}};
            st_q       <= S_IDLE;
            idx_q      <= '0;
            n_q        <= '0;
            r_sum_q    <= '0; g_sum_q <= '0; b_sum_q <= '0;
            r_next_q   <= '0; g_next_q <= '0; b_next_q <= '0;
            seeded_q   <= 1'b1;
        end else begin
            // cadence: down-count; reload to all-ones after a tick
            if (tick) step_cnt_q <= {CNTW{1'b1}};
            else      step_cnt_q <= step_cnt_q - 1'b1;

            // commit all three colors together at end of sweep
            if (st_q == S_WRITE && idx_q == 6'd63) begin
                r_state <= r_next_d;
                g_state <= g_next_d;
                b_state <= b_next_d;
            end

            // pipeline regs
            st_q     <= st_d;
            idx_q    <= idx_d;
            n_q      <= n_d;
            r_sum_q  <= r_sum_d;
            g_sum_q  <= g_sum_d;
            b_sum_q  <= b_sum_d;
            r_next_q <= r_next_d;
            g_next_q <= g_next_d;
            b_next_q <= b_next_d;
        end
    end

    // === GRB output (no framebuffer) ===
    logic [7:0] r8, g8, b8;
    always_comb begin
        r8 = r_state[pixel] ? 8'hFF : 8'h00;
        g8 = g_state[pixel] ? 8'hFF : 8'h00;
        b8 = b_state[pixel] ? 8'hFF : 8'h00;
    end

    logic [23:0] shift_reg;
    logic ws_shift, ws_out;
    always_ff @(posedge clk) begin
        if (load_sreg)   shift_reg <= {g8, r8, b8}; // GRB
        else if (ws_shift) shift_reg <= {shift_reg[22:0], 1'b0};
    end

    ws2812b u_ws(
        .clk(clk),
        .serial_in(shift_reg[23]),
        .transmit(transmit_pixel),
        .ws2812b_out(ws_out),
        .shift(ws_shift)
    );

    controller u_ctrl(
        .clk(clk),
        .load_sreg(load_sreg),
        .transmit_pixel(transmit_pixel),
        .pixel(pixel),
    );

    assign _48b = ws_out;
    assign _45a = ~ws_out;
endmodule
