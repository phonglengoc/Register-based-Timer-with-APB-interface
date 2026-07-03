`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05.06.2026 22:09:59
// Design Name: 
// Module Name: timer_core
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module timer_core (
    input  wire        sys_clk,
    input  wire        sys_rst_n,

    // --- Giao tiếp với ngoại vi ---
    input  wire        dbg_mode,
    output wire        tim_int,

    // --- Giao tiếp với Lễ tân (apb_slave_fsm) ---
    input  wire        apb_write_en,
    input  wire        apb_read_en,
    input  wire [11:0] apb_addr,
    input  wire [31:0] apb_wdata,
    input  wire [3:0]  apb_wstrb,

    output reg  [31:0] apb_rdata,
    output wire        err_cond_o
);

// ====================================================================
// 1. KHAI BÁO THANH GHI VÀ DÂY NỘI BỘ
// ====================================================================
// Thanh ghi TCR (0x00)
reg        tcr_timer_en;
reg        tcr_div_en;
reg [3:0]  tcr_div_val;

// Biến đếm chính (TDR0 - 0x04 và TDR1 - 0x08)
reg [63:0] cnt;

// Thanh ghi so sánh (TCMP0 - 0x0C và TCMP1 - 0x10)
reg [63:0] tcmp;

// Thanh ghi Ngắt (TIER - 0x14 và TISR - 0x18)
reg        tier_int_en;
reg        tisr_int_st;

// Thanh ghi Điều khiển Halted (THCSR - 0x1C)
reg        thcsr_halt_req;
wire       thcsr_halt_ack;

// Dây phụ trợ
reg        timer_en_d;    // Lưu trạng thái timer_en nhịp trước
wire       timer_en_fall; // Dò sườn xuống (H->L) của timer_en
reg [7:0]  limit;         // Mốc giới hạn của bộ chia tần
reg [7:0]  ps_cnt;        // Bộ đếm chia tần (Prescaler Counter)
wire       tick;          // Xung nhịp cho phép Counter tăng 1
wire       int_set;       // Cờ nổ ngắt
wire       is_halted;     // Cờ đang bị đóng băng

// ====================================================================
// 2. ERROR HANDLING (Phát hiện lỗi truy cập APB) - Báo ra FSM
// ====================================================================
wire is_tcr_write = (apb_addr == 12'h000);
// Lỗi 1: Ghi giá trị cấm vào div_val (> 8)
wire invalid_div  = (apb_wdata[11:8] > 4'b1000) && apb_wstrb[1];
// Lỗi 2: Thay đổi div_val hoặc div_en khi Timer đang chạy (timer_en = 1)
wire changing_div = ( (apb_wdata[11:8] != tcr_div_val) && apb_wstrb[1] ) || 
                    ( (apb_wdata[1]  != tcr_div_en)  && apb_wstrb[0] );

assign err_cond_o = is_tcr_write && (invalid_div || (tcr_timer_en && changing_div));

// ====================================================================
// 3. PRESCALER LOGIC (Bộ chia tần số đếm)
// ====================================================================
// Bảng dịch div_val sang giới hạn đếm
always @(*) begin
    case (tcr_div_val)
        4'b0000: limit = 8'd0;
        4'b0001: limit = 8'd1;
        4'b0010: limit = 8'd3;
        4'b0011: limit = 8'd7;
        4'b0100: limit = 8'd15;
        4'b0101: limit = 8'd31;
        4'b0110: limit = 8'd63;
        4'b0111: limit = 8'd127;
        4'b1000: limit = 8'd255;
        default: limit = 8'd0;
    endcase
end

assign is_halted = dbg_mode & thcsr_halt_req;
assign thcsr_halt_ack = is_halted;

// Bộ đếm chia tần (chạy ngầm)
always @(posedge sys_clk or negedge sys_rst_n) begin
    if (!sys_rst_n) begin
        ps_cnt <= 8'd0;
    end else if (timer_en_fall || !tcr_timer_en) begin
        ps_cnt <= 8'd0;
    end else if (!is_halted && tcr_div_en) begin
        if (ps_cnt >= limit) ps_cnt <= 8'd0;
        else                 ps_cnt <= ps_cnt + 1'b1;
    end
end

// Xung cho phép bộ đếm chính nhích 1 nhịp
assign tick = (!tcr_div_en) || (ps_cnt == limit);

// ====================================================================
// 4. MAIN DATAPATH (Viết/Đọc Thanh Ghi + Lõi Đếm + Ngắt)
// ====================================================================
// Dò sườn xuống (H->L) của timer_en để Clear Counter (Tính năng Advanced)
always @(posedge sys_clk or negedge sys_rst_n) begin
    if (!sys_rst_n) timer_en_d <= 1'b0;
    else            timer_en_d <= tcr_timer_en;
end
assign timer_en_fall = timer_en_d & ~tcr_timer_en;

assign int_set = (cnt == tcmp);
assign tim_int = tier_int_en & tisr_int_st;

// KHỐI TUẦN TỰ: Ghi dữ liệu và Hoạt động tự động
always @(posedge sys_clk or negedge sys_rst_n) begin
    if (!sys_rst_n) begin
        // Reset toàn bộ thanh ghi về Default Value
        tcr_timer_en   <= 1'b0;
        tcr_div_en     <= 1'b0;
        tcr_div_val    <= 4'b0001;
        cnt            <= 64'd0;
        tcmp           <= 64'hFFFF_FFFF_FFFF_FFFF;
        tier_int_en    <= 1'b0;
        tisr_int_st    <= 1'b0;
        thcsr_halt_req <= 1'b0;
    end 
    else begin
        // --------------------------------------------------------
        // A. CẬP NHẬT TỪ APB BUS (Ưu tiên cao hơn nếu có lệnh Ghi)
        // --------------------------------------------------------
        if (apb_write_en) begin
            case (apb_addr)
                12'h000: begin // Ghi TCR
                    if (apb_wstrb[0]) {tcr_div_en, tcr_timer_en} <= apb_wdata[1:0];
                    if (apb_wstrb[1]) tcr_div_val                <= apb_wdata[11:8];
                end
                12'h004: begin // Ghi TDR0 (32-bit thấp của cnt)
                    if (apb_wstrb[0]) cnt[7:0]   <= apb_wdata[7:0];
                    if (apb_wstrb[1]) cnt[15:8]  <= apb_wdata[15:8];
                    if (apb_wstrb[2]) cnt[23:16] <= apb_wdata[23:16];
                    if (apb_wstrb[3]) cnt[31:24] <= apb_wdata[31:24];
                end
                12'h008: begin // Ghi TDR1 (32-bit cao của cnt)
                    if (apb_wstrb[0]) cnt[39:32] <= apb_wdata[7:0];
                    if (apb_wstrb[1]) cnt[47:40] <= apb_wdata[15:8];
                    if (apb_wstrb[2]) cnt[55:48] <= apb_wdata[23:16];
                    if (apb_wstrb[3]) cnt[63:56] <= apb_wdata[31:24];
                end
                12'h00C: begin // Ghi TCMP0
                    if (apb_wstrb[0]) tcmp[7:0]   <= apb_wdata[7:0];
                    if (apb_wstrb[1]) tcmp[15:8]  <= apb_wdata[15:8];
                    if (apb_wstrb[2]) tcmp[23:16] <= apb_wdata[23:16];
                    if (apb_wstrb[3]) tcmp[31:24] <= apb_wdata[31:24];
                end
                12'h010: begin // Ghi TCMP1
                    if (apb_wstrb[0]) tcmp[39:32] <= apb_wdata[7:0];
                    if (apb_wstrb[1]) tcmp[47:40] <= apb_wdata[15:8];
                    if (apb_wstrb[2]) tcmp[55:48] <= apb_wdata[23:16];
                    if (apb_wstrb[3]) tcmp[63:56] <= apb_wdata[31:24];
                end
                12'h014: begin // Ghi TIER
                    if (apb_wstrb[0]) tier_int_en <= apb_wdata[0];
                end
                12'h018: begin // Ghi TISR (RW1C - Write 1 to Clear)
                    if (apb_wstrb[0] && apb_wdata[0] == 1'b1) tisr_int_st <= 1'b0;
                end
                12'h01C: begin // Ghi THCSR
                    if (apb_wstrb[0]) thcsr_halt_req <= apb_wdata[0];
                end
                default: ; // Write Ignored
            endcase
        end

        // --------------------------------------------------------
        // B. HOẠT ĐỘNG TỰ ĐỘNG CỦA PHẦN CỨNG (Chạy song song/độc lập)
        // --------------------------------------------------------
        // 1. Logic Counter
        if (timer_en_fall) begin
            cnt <= 64'd0; // Clear phần cứng khi tắt
        end 
        else if (is_halted) begin
            cnt <= cnt;   // Đóng băng đếm khi Debug
        end 
        else if (tcr_timer_en && tick && !(apb_write_en && (apb_addr == 12'h004 || apb_addr == 12'h008))) begin
            // Chỉ đếm khi đang chạy, nhận được tick, và CPU KHÔNG đang ghi đè TDR
            cnt <= cnt + 1'b1;
        end

        // 2. Logic Cờ Ngắt (Luôn chạy để soi cnt == tcmp)
        // Nếu CPU không đang xóa cờ ngắt (RW1C), và mạch phát hiện bằng nhau -> Kéo cờ lên 1
        if (!(apb_write_en && apb_addr == 12'h018 && apb_wstrb[0] && apb_wdata[0])) begin
            if (int_set) tisr_int_st <= 1'b1;
        end
    end
end

// KHỐI TỔ HỢP: Đọc dữ liệu ra Bus APB
always @(*) begin
    apb_rdata = 32'h0; // Mặc định Read As Zero cho các vùng cấm
    if (apb_read_en) begin
        case (apb_addr)
            12'h000: apb_rdata = {20'd0, tcr_div_val, 6'd0, tcr_div_en, tcr_timer_en};
            12'h004: apb_rdata = cnt[31:0];
            12'h008: apb_rdata = cnt[63:32];
            12'h00C: apb_rdata = tcmp[31:0];
            12'h010: apb_rdata = tcmp[63:32];
            12'h014: apb_rdata = {31'd0, tier_int_en};
            12'h018: apb_rdata = {31'd0, tisr_int_st};
            12'h01C: apb_rdata = {30'd0, thcsr_halt_ack, thcsr_halt_req};
            default: apb_rdata = 32'h0;
        endcase
    end
end

endmodule