`timescale 1ns / 1ps

module timer_top (
    input  wire        sys_clk,
    input  wire        sys_rst_n,
    
    // APB Bus Interface
    input  wire        tim_psel,
    input  wire        tim_penable,
    input  wire        tim_pwrite,
    input  wire [11:0] tim_paddr,
    input  wire [31:0] tim_pwdata,
    input  wire [3:0]  tim_pstrb,
    output wire [31:0] tim_prdata,
    output wire        tim_pready,
    output wire        tim_pslverr,
    
    // Timer specific
    input  wire        dbg_mode,
    output wire        tim_int
);

// ====================================================================
// INTERNAL WIRES (Kết nối giữa Lễ tân và Lõi Timer)
// ====================================================================
wire        int_write_en;   // APB báo có lệnh GHI hợp lệ
wire        int_read_en;    // APB báo có lệnh ĐỌC hợp lệ
wire [11:0] int_addr;       // Địa chỉ đã được APB lọc
wire [31:0] int_wdata;      // Dữ liệu cần ghi
wire [3:0]  int_wstrb;      // Mặt nạ Byte
wire [31:0] int_rdata;      // Dữ liệu Lõi trả về cho APB

wire        int_err_cond;   // Lõi báo ngược lại APB: "Có lỗi truy cập cấm!"

// ====================================================================
// 1. INSTANTIATE APB SLAVE INTERFACE (Khối Lễ tân)
// ====================================================================
apb_slave_fsm u_apb_if (
    .sys_clk       (sys_clk),
    .sys_rst_n     (sys_rst_n),
    
    // Nối với Bus ngoài
    .tim_psel      (tim_psel),
    .tim_penable   (tim_penable),
    .tim_pwrite    (tim_pwrite),
    .tim_paddr     (tim_paddr),
    .tim_pwdata    (tim_pwdata),
    .tim_pstrb     (tim_pstrb),
    .tim_prdata    (tim_prdata),
    .tim_pready    (tim_pready),
    .tim_pslverr   (tim_pslverr),
    
    // Nối với Lõi trong
    .err_cond_i    (int_err_cond),
    .rdata_i       (int_rdata),
    
    .write_en_o    (int_write_en),
    .read_en_o     (int_read_en),
    .addr_o        (int_addr),
    .wdata_o       (int_wdata),
    .wstrb_o       (int_wstrb)
);

// ====================================================================
// 2. INSTANTIATE TIMER CORE (Khối Lõi + Thanh ghi)
// ====================================================================
timer_core u_timer_core (
    .sys_clk       (sys_clk),
    .sys_rst_n     (sys_rst_n),
    
    // Nối với ngoại vi
    .dbg_mode      (dbg_mode),
    .tim_int       (tim_int),
    
    // Nối với Lễ tân APB
    .apb_write_en  (int_write_en),
    .apb_read_en   (int_read_en),
    .apb_addr      (int_addr),
    .apb_wdata     (int_wdata),
    .apb_wstrb     (int_wstrb),
    
    .apb_rdata     (int_rdata),
    .err_cond_o    (int_err_cond)
);

endmodule