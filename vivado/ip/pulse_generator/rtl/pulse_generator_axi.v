`timescale 1ns / 1ps

module pulse_generator_axi (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 s_axi_aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME s_axi_aclk, ASSOCIATED_BUSIF S_AXI, ASSOCIATED_RESET s_axi_aresetn" *)
    input  wire        s_axi_aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 s_axi_aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME s_axi_aresetn, POLARITY ACTIVE_LOW" *)
    input  wire        s_axi_aresetn,

    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR" *) input  wire [31:0] s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWPROT" *) input  wire [2:0]  s_axi_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *) input  wire        s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *) output wire        s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *)  input  wire [31:0] s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *)  input  wire [3:0]  s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *) input  wire        s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *) output wire        s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *)  output reg  [1:0]  s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *) output reg         s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *) input  wire        s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *) input  wire [31:0] s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARPROT" *) input  wire [2:0]  s_axi_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *) input  wire        s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *) output wire        s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *)  output reg  [31:0] s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *)  output reg  [1:0]  s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *) output reg         s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *) input  wire        s_axi_rready,

    input  wire        pulse_in,
    input  wire        pulse_in_2,
    output wire        pulse_out,
    output wire        pulse_out_2,
    output wire        pulse_out_2_n
);
    // L19 uses bank 0x00 and L20 uses bank 0x20.
    // 0x00: delay in single mode, ON time in continuous mode.
    // 0x04: pulse width in single mode, OFF time in continuous mode.
    // 0x08: bit 0 inverts the physical trigger polarity, bit 1 inverts the output.
    // 0x0c: mode, enable, and virtual input selection in bits 0, 1, and 2.
    // 0x10: write 1 to trigger an immediate pulse when virtual input is selected.
    // 0x14 and 0x18: 32-bit real and virtual guard intervals.
    reg [15:0] duration_a [0:1];
    reg [15:0] duration_b [0:1];
    reg [1:0] polarity [0:1];
    reg [2:0] control [0:1];
    reg [1:0] config_changed;
    reg [1:0] exec_trigger;

    reg [31:0] guard_real [0:1];
    reg [31:0] guard_virtual [0:1];

    (* ASYNC_REG = "TRUE" *) reg [1:0] input_meta;
    (* ASYNC_REG = "TRUE" *) reg [1:0] input_sync;
    reg [1:0] sync_valid;

    reg aw_held;
    reg [31:0] awaddr_held;
    reg w_held;
    reg [31:0] wdata_held;
    reg [3:0] wstrb_held;
    wire write_channel = awaddr_held[5];
    wire read_channel = s_axi_araddr[5];
    wire [1:0] outputs;
    assign {pulse_out_2, pulse_out} = outputs;
    assign pulse_out_2_n = ~outputs[1];

    assign s_axi_awready = !aw_held && !s_axi_bvalid;
    assign s_axi_wready = !w_held && !s_axi_bvalid;
    assign s_axi_arready = !s_axi_rvalid;

    genvar channel;
    generate
        for (channel = 0; channel < 2; channel = channel + 1) begin : channels
            pulse_generator_core core (
                .clk(s_axi_aclk),
                .resetn(s_axi_aresetn),
                .enable(control[channel][1]),
                .continuous(control[channel][0]),
                .invert_input(polarity[channel][0]),
                .invert_output(polarity[channel][1]),
                .duration_a(duration_a[channel]),
                .duration_b(duration_b[channel]),
                .config_changed(config_changed[channel]),
                .exec_trigger(exec_trigger[channel]),
                .virtual_selected(control[channel][2]),
                .input_sync(input_sync[channel]),
                .input_valid(sync_valid[1]),
                .guard_real(guard_real[channel]),
                .guard_virtual(guard_virtual[channel]),
                .pulse_out(outputs[channel]),
                .busy()
            );
        end
    endgenerate

    integer i;
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            for (i = 0; i < 2; i = i + 1) begin
                duration_a[i] <= 16'd0;
                duration_b[i] <= 16'd1;
                polarity[i] <= 2'b00;
                control[i] <= 3'b000;
                guard_real[i] <= 32'd0;
                guard_virtual[i] <= 32'd0;
            end
            config_changed <= 2'b00;
            exec_trigger <= 2'b00;
            input_meta <= 2'b00;
            input_sync <= 2'b00;
            sync_valid <= 2'b00;
            aw_held <= 1'b0;
            awaddr_held <= 32'd0;
            w_held <= 1'b0;
            wdata_held <= 32'd0;
            wstrb_held <= 4'd0;
            s_axi_bresp <= 2'b00;
            s_axi_bvalid <= 1'b0;
            s_axi_rdata <= 32'd0;
            s_axi_rresp <= 2'b00;
            s_axi_rvalid <= 1'b0;
        end else begin
            config_changed <= 2'b00;
            exec_trigger <= 2'b00;
            input_meta <= {pulse_in_2, pulse_in};
            input_sync <= input_meta;
            sync_valid <= {sync_valid[0], 1'b1};

            if (s_axi_awvalid && s_axi_awready) begin
                awaddr_held <= s_axi_awaddr;
                aw_held <= 1'b1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                wdata_held <= s_axi_wdata;
                wstrb_held <= s_axi_wstrb;
                w_held <= 1'b1;
            end
            if (aw_held && w_held && !s_axi_bvalid) begin
                aw_held <= 1'b0;
                w_held <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp <= 2'b00;
                case (awaddr_held[15:0] & 16'hffdf)
                    16'h0000: begin
                        if (wstrb_held[0]) duration_a[write_channel][7:0] <= wdata_held[7:0];
                        if (wstrb_held[1]) duration_a[write_channel][15:8] <= wdata_held[15:8];
                        config_changed[write_channel] <= wstrb_held[0] || wstrb_held[1];
                    end
                    16'h0004: begin
                        if (wstrb_held[0]) duration_b[write_channel][7:0] <= wdata_held[7:0];
                        if (wstrb_held[1]) duration_b[write_channel][15:8] <= wdata_held[15:8];
                        config_changed[write_channel] <= wstrb_held[0] || wstrb_held[1];
                    end
                    16'h0008: begin
                        if (wstrb_held[0]) polarity[write_channel] <= wdata_held[1:0];
                        config_changed[write_channel] <= wstrb_held[0];
                    end
                    16'h000c: begin
                        if (wstrb_held[0]) control[write_channel] <= wdata_held[2:0];
                        config_changed[write_channel] <= wstrb_held[0];
                    end
                    16'h0010: exec_trigger[write_channel] <= wstrb_held[0] && wdata_held[0];
                    16'h0014: begin
                        if (wstrb_held[0]) guard_real[write_channel][7:0] <= wdata_held[7:0];
                        if (wstrb_held[1]) guard_real[write_channel][15:8] <= wdata_held[15:8];
                        if (wstrb_held[2]) guard_real[write_channel][23:16] <= wdata_held[23:16];
                        if (wstrb_held[3]) guard_real[write_channel][31:24] <= wdata_held[31:24];
                    end
                    16'h0018: begin
                        if (wstrb_held[0]) guard_virtual[write_channel][7:0] <= wdata_held[7:0];
                        if (wstrb_held[1]) guard_virtual[write_channel][15:8] <= wdata_held[15:8];
                        if (wstrb_held[2]) guard_virtual[write_channel][23:16] <= wdata_held[23:16];
                        if (wstrb_held[3]) guard_virtual[write_channel][31:24] <= wdata_held[31:24];
                    end
                    default: s_axi_bresp <= 2'b10;
                endcase
            end
            if (s_axi_bvalid && s_axi_bready)
                s_axi_bvalid <= 1'b0;

            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp <= 2'b00;
                case (s_axi_araddr[15:0] & 16'hffdf)
                    16'h0000: s_axi_rdata <= {16'd0, duration_a[read_channel]};
                    16'h0004: s_axi_rdata <= {16'd0, duration_b[read_channel]};
                    16'h0008: s_axi_rdata <= {30'd0, polarity[read_channel]};
                    16'h000c: s_axi_rdata <= {29'd0, control[read_channel]};
                    16'h0010: s_axi_rdata <= 32'd0;
                    16'h0014: s_axi_rdata <= guard_real[read_channel];
                    16'h0018: s_axi_rdata <= guard_virtual[read_channel];
                    default: begin
                        s_axi_rdata <= 32'd0;
                        s_axi_rresp <= 2'b10;
                    end
                endcase
            end
            if (s_axi_rvalid && s_axi_rready)
                s_axi_rvalid <= 1'b0;
        end
    end
endmodule
