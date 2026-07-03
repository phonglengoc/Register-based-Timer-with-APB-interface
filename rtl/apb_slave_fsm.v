`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05.06.2026 21:58:10
// Design Name: 
// Module Name: apb_slave_fsm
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


module apb_slave_fsm (
    input  wire        sys_clk,
    input  wire        sys_rst_n,

    // --- Cổng giao tiếp với APB Bus ---
    input  wire        tim_psel,
    input  wire        tim_penable,
    input  wire        tim_pwrite,
    input  wire [11:0] tim_paddr,
    input  wire [31:0] tim_pwdata,
    input  wire [3:0]  tim_pstrb,
    output reg  [31:0] tim_prdata,
    output reg         tim_pready,
    output reg         tim_pslverr,

    // --- Cổng giao tiếp nội bộ với Khối Lõi (Timer Core) ---
    input  wire        err_cond_i, // Lõi báo lỗi (ví dụ: cấm ghi)
    input  wire [31:0] rdata_i,    // Dữ liệu Lõi trả về khi Đọc

    output reg         write_en_o, // Báo Lõi chốt dữ liệu Ghi
    output reg         read_en_o,  // Báo Lõi chuẩn bị dữ liệu Đọc
    output wire [11:0] addr_o,
    output wire [31:0] wdata_o,
    output wire [3:0]  wstrb_o
);

// Bắn thẳng địa chỉ và dữ liệu thô vào trong Lõi để Lõi tự giải mã
assign addr_o  = tim_paddr;
assign wdata_o = tim_pwdata;
assign wstrb_o = tim_pstrb;

// Định nghĩa các trạng thái (State Encoding)
localparam IDLE   = 2'b00;
localparam SETUP  = 2'b01;
localparam ACCESS = 2'b10;

reg [1:0] state, next_state;
reg       wait_flag, next_wait_flag;

// 1. Chuyển đổi trạng thái (Sequential Logic)
always @(posedge sys_clk or negedge sys_rst_n) begin
    if (!sys_rst_n) begin
        state     <= IDLE;
        wait_flag <= 1'b0;
    end else begin
        state     <= next_state;
        wait_flag <= next_wait_flag;
    end
end

// 2. Logic chuyển trạng thái và xuất tín hiệu (Combinational Logic)
always @(*) begin
    // Khởi tạo giá trị mặc định để tránh sinh ra chốt (latch)
    next_state     = state;
    next_wait_flag = wait_flag;
    tim_pready     = 1'b0;
    tim_pslverr    = 1'b0;
    write_en_o     = 1'b0;
    read_en_o      = 1'b0;
    tim_prdata     = 32'h0;

    case (state)
        IDLE: begin
            next_wait_flag = 1'b0;
            // Chờ CPU chọn IP này (tim_psel = 1)
            if (tim_psel && !tim_penable) begin
                next_state = SETUP;
            end
        end

        SETUP: begin
            if (tim_psel && tim_penable) begin
                next_state = ACCESS;
                // Nếu là lệnh ĐỌC, bật read_en sớm 1 nhịp để Lõi có thời gian xử lý MUX
                if (!tim_pwrite) read_en_o = 1'b1;
            end else begin
                // CPU làm sai luật APB, ép quay về IDLE
                next_state = IDLE; 
            end
        end

        ACCESS: begin
            // Tiếp tục giữ tín hiệu ĐỌC cho Lõi
            if (!tim_pwrite) read_en_o = 1'b1;

            if (wait_flag == 1'b0) begin
                // ==========================================
                // WAIT STATE (Chu kỳ ACCESS thứ 1)
                // ==========================================
                tim_pready     = 1'b0; // Bắt CPU đợi!
                next_wait_flag = 1'b1; // Bật cờ đánh dấu đã đợi xong
            end else begin
                // ==========================================
                // CHỐT GIAO DỊCH (Chu kỳ ACCESS thứ 2)
                // ==========================================
                tim_pready = 1'b1; // Thả CPU đi
                
                // Kiểm tra lỗi từ Lõi dội ngược ra
                if (err_cond_i) begin
                    tim_pslverr = 1'b1; // Trả lỗi Error Handling 
                end else begin
                    tim_pslverr = 1'b0;
                    if (tim_pwrite) begin
                        write_en_o = 1'b1; // Báo Lõi ghi dữ liệu an toàn
                    end else begin
                        tim_prdata = rdata_i; // Hứng dữ liệu từ Lõi ném ra Bus
                    end
                end
                
                // Xong việc, dọn dẹp quay về IDLE
                next_state     = IDLE;
                next_wait_flag = 1'b0;
            end
        end
        
        default: next_state = IDLE;
    endcase
end

endmodule
