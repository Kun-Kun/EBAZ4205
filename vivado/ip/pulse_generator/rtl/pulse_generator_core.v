`timescale 1ns / 1ps

module pulse_generator_core (
    input  wire        clk,
    input  wire        resetn,
    input  wire        enable,
    input  wire        continuous,
    input  wire        invert_input,
    input  wire        invert_output,
    input  wire [15:0] duration_a,
    input  wire [15:0] duration_b,
    input  wire        config_changed,
    input  wire        exec_trigger,
    input  wire        virtual_selected,
    input  wire        input_sync,
    input  wire        input_valid,
    input  wire [31:0] guard_real,
    input  wire [31:0] guard_virtual,
    output wire        pulse_out,
    output wire        busy
);
    localparam [1:0] IDLE = 2'd0;
    localparam [1:0] DELAY = 2'd1;
    localparam [1:0] PULSE = 2'd2;
    localparam [1:0] OFF = 2'd3;

    reg previous_active;
    reg [1:0] state;
    reg [15:0] cycles_left;
    reg [31:0] guard_real_left;
    reg [31:0] guard_virtual_left;

    wire input_active = input_sync ^ invert_input;
    wire input_trigger = input_valid && input_active && !previous_active;
    wire real_guard_open = guard_real == 0 || guard_real_left <= 32'd1;
    wire virtual_guard_open = guard_virtual == 0 || guard_virtual_left <= 32'd1;
    wire selected_trigger = virtual_selected ? exec_trigger : input_trigger;
    wire single_trigger = selected_trigger && duration_b != 0;
    wire immediate_trigger = virtual_selected || duration_a == 0;
    wire single_start_allowed = virtual_selected ? virtual_guard_open : real_guard_open;

    wire single_started = enable && !continuous && !config_changed && single_start_allowed &&
        ((state == IDLE && single_trigger && immediate_trigger) ||
         (state == DELAY && cycles_left == 16'd1));
    assign pulse_out = (enable && state == PULSE) ^ invert_output;
    assign busy = (state != IDLE);

    always @(posedge clk) begin
        if (!resetn || guard_real == 0)
            guard_real_left <= 32'd0;
        else if (single_started && !virtual_selected)
            guard_real_left <= guard_real;
        else if (guard_real_left != 0)
            guard_real_left <= guard_real_left - 32'd1;

        if (!resetn || guard_virtual == 0)
            guard_virtual_left <= 32'd0;
        else if (single_started && virtual_selected)
            guard_virtual_left <= guard_virtual;
        else if (guard_virtual_left != 0)
            guard_virtual_left <= guard_virtual_left - 32'd1;
    end

    always @(posedge clk) begin
        if (!resetn) begin
            previous_active <= 1'b0;
            state <= IDLE;
            cycles_left <= 16'd0;
        end else begin
            previous_active <= input_active;

            if (!enable || config_changed) begin
                state <= IDLE;
                cycles_left <= 16'd0;
            end else begin
                case (state)
                    IDLE: begin
                        if (continuous) begin
                            if (duration_a != 0 && duration_b != 0) begin
                                state <= PULSE;
                                cycles_left <= duration_a;
                            end
                        end else if (single_trigger) begin
                            if (immediate_trigger) begin
                                if (single_start_allowed) begin
                                    state <= PULSE;
                                    cycles_left <= duration_b;
                                end
                            end else begin
                                state <= DELAY;
                                cycles_left <= duration_a;
                            end
                        end
                    end
                    DELAY: begin
                        if (cycles_left == 16'd1) begin
                            state <= single_start_allowed ? PULSE : IDLE;
                            cycles_left <= single_start_allowed ? duration_b : 16'd0;
                        end else begin
                            cycles_left <= cycles_left - 16'd1;
                        end
                    end
                    PULSE: begin
                        if (cycles_left == 16'd1) begin
                            if (continuous) begin
                                state <= OFF;
                                cycles_left <= duration_b;
                            end else begin
                                state <= IDLE;
                                cycles_left <= 16'd0;
                            end
                        end else begin
                            cycles_left <= cycles_left - 16'd1;
                        end
                    end
                    OFF: begin
                        if (cycles_left == 16'd1) begin
                            state <= PULSE;
                            cycles_left <= duration_a;
                        end else begin
                            cycles_left <= cycles_left - 16'd1;
                        end
                    end
                    default: begin
                        state <= IDLE;
                        cycles_left <= 16'd0;
                    end
                endcase
            end
        end
    end
endmodule
