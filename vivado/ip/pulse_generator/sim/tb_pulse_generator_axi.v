`timescale 1ns / 1ps

module tb_pulse_generator_axi;
    reg clk = 0;
    always #5 clk = ~clk;

    reg resetn = 0;
    reg [31:0] awaddr = 0;
    reg [2:0] awprot = 0;
    reg awvalid = 0;
    wire awready;
    reg [31:0] wdata = 0;
    reg [3:0] wstrb = 0;
    reg wvalid = 0;
    wire wready;
    wire [1:0] bresp;
    wire bvalid;
    reg bready = 0;
    reg [31:0] araddr = 0;
    reg [2:0] arprot = 0;
    reg arvalid = 0;
    wire arready;
    wire [31:0] rdata;
    wire [1:0] rresp;
    wire rvalid;
    reg rready = 0;
    reg pulse_in = 0;
    reg pulse_in_2 = 0;
    wire pulse_out;
    wire pulse_out_2;
    wire pulse_out_2_n;
    wire [1:0] outputs = {pulse_out_2, pulse_out};
    integer j;
    integer pulse_edges;
    reg previous_out;
    reg [31:0] read_value;

    pulse_generator_axi dut (
        .s_axi_aclk(clk), .s_axi_aresetn(resetn),
        .s_axi_awaddr(awaddr), .s_axi_awprot(awprot),
        .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb),
        .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arprot(arprot),
        .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp),
        .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .pulse_in(pulse_in), .pulse_in_2(pulse_in_2),
        .pulse_out(pulse_out), .pulse_out_2(pulse_out_2), .pulse_out_2_n(pulse_out_2_n)
    );

    always @(negedge clk) begin
        if ((pulse_out_2 ^ pulse_out_2_n) !== 1'b1)
            $fatal(1, "L17 must drive the inverse of L20");
    end

    task axi_write;
        input [31:0] address;
        input [31:0] data;
        input [3:0] strobes;
        input integer data_delay;
        begin
            fork
                begin
                    @(negedge clk);
                    awaddr = address;
                    awvalid = 1;
                    do @(posedge clk); while (!awready);
                    @(negedge clk);
                    awvalid = 0;
                end
                begin
                    repeat (data_delay) @(negedge clk);
                    @(negedge clk);
                    wdata = data;
                    wstrb = strobes;
                    wvalid = 1;
                    do @(posedge clk); while (!wready);
                    @(negedge clk);
                    wvalid = 0;
                end
            join
            bready = 1;
            do @(negedge clk); while (!bvalid);
            if (bresp !== 2'b00) $fatal(1, "AXI write failed at %h", address);
            @(negedge clk);
            bready = 0;
        end
    endtask

    task axi_read;
        input [31:0] address;
        output [31:0] data;
        begin
            @(negedge clk);
            araddr = address;
            arvalid = 1;
            do @(posedge clk); while (!arready);
            @(negedge clk);
            arvalid = 0;
            while (!rvalid) @(negedge clk);
            if (rresp !== 2'b00) $fatal(1, "AXI read failed at %h", address);
            data = rdata;
            rready = 1;
            @(negedge clk);
            rready = 0;
        end
    endtask

    task expect_exec_pulse;
        input channel;
        input active_level;
        input integer width;
        integer cycle;
        begin
            for (cycle = 0; cycle < 20 && outputs[channel] !== active_level; cycle = cycle + 1)
                @(negedge clk);
            if (outputs[channel] !== active_level) $fatal(1, "EXEC did not start a pulse promptly");
            for (cycle = 0; cycle < width; cycle = cycle + 1) begin
                if (outputs[channel] !== active_level) $fatal(1, "EXEC pulse ended early at clock %0d", cycle);
                @(negedge clk);
            end
            repeat (120) begin
                if (outputs[channel] !== !active_level) $fatal(1, "EXEC pulse was extended or repeated");
                @(negedge clk);
            end
        end
    endtask

    initial begin
        repeat (4) @(negedge clk);
        resetn = 1;
        axi_read(32'h00, read_value);
        if (read_value !== 0) $fatal(1, "Wrong reset delay");
        axi_read(32'h04, read_value);
        if (read_value !== 1) $fatal(1, "Wrong reset width");
        axi_read(32'h24, read_value);
        if (read_value !== 1 || pulse_out_2 !== 0) $fatal(1, "Wrong L20 reset state");
        axi_read(32'h14, read_value);
        if (read_value !== 0) $fatal(1, "Guard must reset to disabled");
        axi_write(32'h14, 32'h0000_ffff, 4'b0011, 0);
        axi_write(32'h14, 32'hffff_0000, 4'b1100, 3);
        axi_read(32'h14, read_value);
        if (read_value !== 32'hffff_ffff) $fatal(1, "Guard byte strobes or 32-bit readback failed");
        axi_read(32'h18, read_value);
        if (read_value !== 0) $fatal(1, "Real guard write changed the virtual guard");
        axi_read(32'h34, read_value);
        if (read_value !== 0) $fatal(1, "Real guard write changed the other channel");
        axi_write(32'h14, 0, 4'b1111, 0);

        axi_write(32'h00, 32'h0000_1234, 4'b0011, 0);
        axi_write(32'h00, 32'h0000_ab00, 4'b0010, 3);
        axi_write(32'h00, 32'h0000_ffff, 4'b0000, 0);
        axi_read(32'h00, read_value);
        if (read_value !== 32'h0000_ab34) $fatal(1, "Byte strobes failed");

        // A synchronized rising edge, three clock delay, two clock pulse.
        axi_write(32'h00, 3, 4'b0011, 0);
        axi_write(32'h04, 2, 4'b0011, 0);
        axi_write(32'h0c, 2, 4'b0001, 0);
        repeat (6) @(negedge clk);
        pulse_in = 1;
        for (j = 1; j <= 10; j = j + 1) begin
            @(negedge clk);
            if (pulse_out !== ((j == 6 || j == 7) ? 1'b1 : 1'b0))
                $fatal(1, "Single pulse timing failed at clock %0d", j);
        end

        // Pulses that arrive during an active cycle must not be queued.
        pulse_in = 0;
        repeat (4) @(negedge clk);
        axi_write(32'h00, 4, 4'b0011, 0);
        axi_write(32'h04, 4, 4'b0011, 0);
        repeat (4) @(negedge clk);
        pulse_edges = 0;
        previous_out = pulse_out;
        pulse_in = 1;
        for (j = 0; j < 20; j = j + 1) begin
            @(negedge clk);
            if (j == 3) pulse_in = 0;
            if (j == 5) pulse_in = 1;
            if (pulse_out && !previous_out) pulse_edges = pulse_edges + 1;
            previous_out = pulse_out;
        end
        if (pulse_edges != 1) $fatal(1, "Input transition was queued while busy");

        // Invert input: a falling edge is the active edge.
        axi_write(32'h0c, 0, 4'b0001, 0);
        axi_write(32'h08, 1, 4'b0001, 0);
        axi_write(32'h00, 0, 4'b0011, 0);
        axi_write(32'h04, 2, 4'b0011, 0);
        pulse_in = 1;
        axi_write(32'h0c, 2, 4'b0001, 0);
        repeat (6) @(negedge clk);
        pulse_in = 0;
        for (j = 1; j <= 6; j = j + 1) begin
            @(negedge clk);
            if (pulse_out !== ((j == 3 || j == 4) ? 1'b1 : 1'b0))
                $fatal(1, "Inverted input timing failed at clock %0d", j);
        end

        // EXEC bypasses the external delay and a busy write does not extend the pulse.
        axi_write(32'h08, 0, 4'b0001, 0);
        axi_write(32'h00, 100, 4'b0011, 0);
        axi_write(32'h04, 12, 4'b0011, 0);
        axi_write(32'h0c, 6, 4'b0001, 0);
        fork
            expect_exec_pulse(1'b0, 1'b1, 12);
            begin
                axi_write(32'h10, 1, 4'b1111, 3);
                axi_write(32'h10, 1, 4'b0001, 0);
            end
        join
        axi_read(32'h10, read_value);
        if (read_value !== 0) $fatal(1, "EXEC command latched in readback");

        // EXEC can be written again and honors active-low polarity and a one-clock width.
        axi_write(32'h08, 3, 4'b0001, 0);
        axi_write(32'h04, 1, 4'b0011, 0);
        fork
            expect_exec_pulse(1'b0, 1'b0, 1);
            axi_write(32'h10, 1, 4'b0001, 0);
        join

        // Zero data, an inactive byte strobe, zero width, and disabled mode suppress EXEC.
        axi_write(32'h08, 0, 4'b0001, 0);
        fork
            begin
                repeat (150) begin
                    @(negedge clk);
                    if (pulse_out !== 0) $fatal(1, "Unexpected EXEC pulse");
                end
            end
            begin
                axi_write(32'h10, 0, 4'b0001, 0);
                axi_write(32'h10, 1, 4'b0010, 0);
                axi_write(32'h04, 0, 4'b0011, 0);
                axi_write(32'h10, 1, 4'b0001, 0);
                axi_write(32'h0c, 4, 4'b0001, 0);
                axi_write(32'h04, 1, 4'b0011, 0);
                axi_write(32'h10, 1, 4'b0001, 0);
            end
        join

        // L19 repeats three ON clocks and two OFF clocks during L20 configuration.
        axi_write(32'h0c, 0, 4'b0001, 0);
        axi_write(32'h08, 0, 4'b0001, 0);
        axi_write(32'h00, 3, 4'b0011, 0);
        axi_write(32'h04, 2, 4'b0011, 0);
        axi_write(32'h0c, 3, 4'b0001, 0);
        wait (pulse_out == 1);
        fork
            begin
                for (j = 0; j < 15; j = j + 1) begin
                    @(negedge clk);
                    if (pulse_out !== ((j % 5) < 3))
                        $fatal(1, "Continuous pulse timing failed at clock %0d", j);
                end
            end
            begin
                axi_write(32'h10, 1, 4'b0001, 0);
                axi_write(32'h28, 2, 4'b0001, 0);
            end
        join
        if (pulse_out_2 !== 1) $fatal(1, "Disabled L20 did not drive the configured high idle level");

        // Output inversion changes both active and idle electrical levels.
        axi_write(32'h08, 2, 4'b0001, 0);
        repeat (5) @(negedge clk);
        wait (pulse_out == 0);
        for (j = 0; j < 10; j = j + 1) begin
            @(negedge clk);
            if (pulse_out !== ((j % 5) >= 3))
                $fatal(1, "Inverted output timing failed at clock %0d", j);
        end
        axi_write(32'h0c, 0, 4'b0001, 0);
        repeat (3) @(negedge clk);
        if (pulse_out !== 1) $fatal(1, "Inverted idle level failed");

        // Two banks have independent settings and EXEC starts only the addressed output.
        axi_write(32'h20, 7, 4'b0011, 0);
        axi_write(32'h24, 3, 4'b0011, 0);
        axi_read(32'h20, read_value);
        if (read_value !== 7) $fatal(1, "Wrong L20 delay");
        axi_read(32'h00, read_value);
        if (read_value !== 3) $fatal(1, "L20 configuration changed the L19 bank");
        axi_write(32'h08, 0, 4'b0001, 0);
        axi_write(32'h0c, 2, 4'b0001, 0);
        axi_write(32'h2c, 6, 4'b0001, 0);
        fork
            expect_exec_pulse(1'b1, 1'b0, 3);
            axi_write(32'h30, 1, 4'b1111, 3);
            begin
                repeat (20) begin
                    @(negedge clk);
                    if (pulse_out !== 0) $fatal(1, "L20 EXEC also triggered L19");
                end
            end
        join

        // J20 and J18 start only their own channels.
        axi_write(32'h2c, 2, 4'b0001, 0);
        pulse_in = 1;
        for (j = 1; j <= 18; j = j + 1) begin
            @(negedge clk);
            if (j == 2) pulse_in_2 = 1;
            if (pulse_out !== (j == 6 || j == 7)) $fatal(1, "L19 timing failed at clock %0d", j);
            if (pulse_out_2 !== !(j >= 12 && j <= 14)) $fatal(1, "L20 timing failed at clock %0d", j);
        end

        // A disabled pin stays driven even when EXEC is written or J18 changes.
        axi_write(32'h2c, 4, 4'b0001, 0);
        pulse_in = 0;
        pulse_in_2 = 0;
        fork
            axi_write(32'h30, 1, 4'b0001, 0);
            begin
                for (j = 1; j <= 19; j = j + 1) begin
                    @(negedge clk);
                    if (j == 4) pulse_in_2 = 1;
                    if (pulse_out_2 !== 1) $fatal(1, "Disabled L20 left its high idle level");
                end
            end
        join
        axi_write(32'h28, 0, 4'b0001, 0);
        if (pulse_out_2 !== 0) $fatal(1, "Disabled L20 did not drive its low idle level");

        // The J20 guard does not block J18 or arbitrate simultaneous starts.
        pulse_in = 0;
        pulse_in_2 = 0;
        axi_write(32'h00, 0, 4'b0011, 0);
        axi_write(32'h20, 0, 4'b0011, 0);
        axi_write(32'h2c, 2, 4'b0001, 0);
        axi_write(32'h14, 32, 4'b1111, 0);
        pulse_in = 1;
        pulse_in_2 = 1;
        for (j = 1; j <= 40; j = j + 1) begin
            @(negedge clk);
            if (j == 5 || j == 15) begin
                pulse_in = 0;
                pulse_in_2 = 0;
            end
            if (j == 10 || j == 32) begin
                pulse_in = 1;
                pulse_in_2 = 1;
            end
            if (pulse_out !== (j == 3 || j == 4 || j == 35 || j == 36))
                $fatal(1, "J20 guard timing failed at clock %0d", j);
            if (pulse_out_2 !== ((j >= 3 && j <= 5) || (j >= 13 && j <= 15) || (j >= 35 && j <= 37)))
                $fatal(1, "J18 was affected by the J20 guard at clock %0d", j);
        end

        // Switching to virtual 1 bypasses the active J20 guard.
        axi_write(32'h0c, 6, 4'b0001, 0);
        fork
            expect_exec_pulse(1'b0, 1'b1, 2);
            axi_write(32'h10, 1, 4'b0001, 0);
        join

        // Virtual 2 uses immediate EXEC while J18 is deselected.
        pulse_in_2 = 0;
        axi_write(32'h20, 7, 4'b0011, 0);
        axi_write(32'h38, 32'h8000_0000, 4'b1111, 0);
        axi_write(32'h2c, 6, 4'b0001, 0);
        pulse_in_2 = 1;
        repeat (14) begin
            @(negedge clk);
            if (pulse_out_2 !== 0) $fatal(1, "J18 triggered L20 in virtual mode");
        end
        fork
            expect_exec_pulse(1'b1, 1'b1, 3);
            begin
                axi_write(32'h30, 1, 4'b0001, 0);
                axi_write(32'h30, 1, 4'b0001, 0);
                repeat (20) begin
                    @(negedge clk);
                    if (pulse_out !== 0) $fatal(1, "Virtual 2 also triggered L19");
                end
            end
        join
        // Virtual 2's guard does not block virtual 1.
        fork
            expect_exec_pulse(1'b0, 1'b1, 2);
            axi_write(32'h10, 1, 4'b0001, 0);
        join
        pulse_in_2 = 0;
        axi_write(32'h2c, 2, 4'b0001, 0);
        pulse_in_2 = 1;
        for (j = 1; j <= 14; j = j + 1) begin
            @(negedge clk);
            if (pulse_out_2 !== (j >= 10 && j <= 12)) $fatal(1, "Virtual guard affected J18");
        end
        fork
            axi_write(32'h30, 1, 4'b0001, 0);
            begin
                repeat (8) begin
                    @(negedge clk);
                    if (pulse_out_2 !== 0) $fatal(1, "EXEC started a pulse with J18 selected");
                end
            end
        join
        axi_write(32'h38, 0, 4'b1111, 0);
        axi_write(32'h2c, 6, 4'b0001, 0);
        fork
            expect_exec_pulse(1'b1, 1'b1, 3);
            axi_write(32'h30, 1, 4'b0001, 0);
        join

        // An external edge can be accepted before its delayed start is suppressed by J18's guard.
        pulse_in_2 = 0;
        axi_write(32'h34, 32, 4'b1111, 0);
        axi_write(32'h2c, 2, 4'b0001, 0);
        pulse_in_2 = 1;
        for (j = 1; j <= 45; j = j + 1) begin
            @(negedge clk);
            if (j == 12) pulse_in_2 = 0;
            if (j == 20) pulse_in_2 = 1;
            if (pulse_out_2 !== (j >= 10 && j <= 12)) $fatal(1, "J18 guard failed at clock %0d", j);
        end

        // Exercise both complementary outputs in channel 2 continuous mode.
        axi_write(32'h20, 4, 4'b0011, 0);
        axi_write(32'h2c, 3, 4'b0001, 0);
        wait (pulse_out_2 == 1);
        for (j = 0; j < 14; j = j + 1) begin
            @(negedge clk);
            if (pulse_out_2 !== ((j % 7) < 4)) $fatal(1, "L20 continuous timing failed at clock %0d", j);
        end

        $display("pulse_generator_axi: all tests passed");
        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "Simulation timed out");
    end
endmodule
