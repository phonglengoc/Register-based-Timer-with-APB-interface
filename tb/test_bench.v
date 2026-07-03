`timescale 1ns / 1ps

module test_bench();

    reg sys_clk;
    reg sys_rst_n;
    
    // APB Bus Interface
    reg        tim_psel;
    reg        tim_penable;
    reg        tim_pwrite;
    reg [11:0] tim_paddr;
    reg [31:0] tim_pwdata;
    reg [3:0]  tim_pstrb;
    wire [31:0] tim_prdata;
    wire        tim_pready;
    wire        tim_pslverr;
    
    // Timer specific
    reg         dbg_mode;
    wire        tim_int;
    
    // DUT
    timer_top u_dut (
        .sys_clk(sys_clk),
        .sys_rst_n(sys_rst_n),
        .tim_psel(tim_psel),
        .tim_penable(tim_penable),
        .tim_pwrite(tim_pwrite),
        .tim_paddr(tim_paddr),
        .tim_pwdata(tim_pwdata),
        .tim_pstrb(tim_pstrb),
        .tim_prdata(tim_prdata),
        .tim_pready(tim_pready),
        .tim_pslverr(tim_pslverr),
        .dbg_mode(dbg_mode),
        .tim_int(tim_int)
    );

    // Clock gen
    initial begin
        sys_clk = 0;
        forever #5 sys_clk = ~sys_clk;
    end

    // Error counting
    integer err_count = 0;

    // APB Tasks
    task apb_write_strobe;
        input [11:0] addr;
        input [31:0] data;
        input [3:0]  strobe;
        begin
            @(posedge sys_clk);
            #1; // after posedge
            tim_psel = 1;
            tim_penable = 0;
            tim_pwrite = 1;
            tim_paddr = addr;
            tim_pwdata = data;
            tim_pstrb = strobe;
            
            @(posedge sys_clk);
            #1;
            tim_penable = 1;
            
            wait(tim_pready);
            @(posedge sys_clk);
            #1;
            tim_psel = 0;
            tim_penable = 0;
            tim_pwrite = 0;
            tim_pstrb = 0;
        end
    endtask

    task apb_write;
        input [11:0] addr;
        input [31:0] data;
        begin
            apb_write_strobe(addr, data, 4'b1111);
        end
    endtask
    
    task apb_write_check_slverr;
        input [11:0] addr;
        input [31:0] data;
        begin
            @(posedge sys_clk);
            #1;
            tim_psel = 1;
            tim_penable = 0;
            tim_pwrite = 1;
            tim_paddr = addr;
            tim_pwdata = data;
            tim_pstrb = 4'b1111;
            
            @(posedge sys_clk);
            #1;
            tim_penable = 1;
            
            wait(tim_pready);
            #1; // sample after pready
            if (!tim_pslverr) begin
                $display("ERROR at %0t: Expected PSLVERR on Write ADDR 0x%0h but got 0", $time, addr);
                err_count = err_count + 1;
            end
            @(posedge sys_clk);
            #1;
            tim_psel = 0;
            tim_penable = 0;
            tim_pwrite = 0;
            tim_pstrb = 0;
        end
    endtask

    task apb_read_check;
        input [11:0] addr;
        input [31:0] exp_data;
        output [31:0] data;
        begin
            @(posedge sys_clk);
            #1;
            tim_psel = 1;
            tim_penable = 0;
            tim_pwrite = 0;
            tim_paddr = addr;
            tim_pwdata = 0;
            tim_pstrb = 0;
            
            @(posedge sys_clk);
            #1;
            tim_penable = 1;
            
            wait(tim_pready);
            #1;
            data = tim_prdata;
            if (addr == 12'h100 && !tim_pslverr) begin
                $display("ERROR at %0t: Expected PSLVERR on Read ADDR 0x%0h but got 0", $time, addr);
                err_count = err_count + 1;
            end
            else if (addr != 12'h100 && data !== exp_data) begin
                $display("ERROR at %0t: Read ADDR 0x%0h. Expected 0x%0h, Got 0x%0h", $time, addr, exp_data, data);
                err_count = err_count + 1;
            end
            @(posedge sys_clk);
            #1;
            tim_psel = 0;
            tim_penable = 0;
        end
    endtask

    task apb_aborted_trans;
        begin
            @(posedge sys_clk);
            #1;
            tim_psel = 1;
            tim_penable = 0;
            @(posedge sys_clk);
            #1;
            tim_psel = 0; // abort
            tim_penable = 0;
            @(posedge sys_clk);
        end
    endtask

    integer i;
    reg [31:0] rdata;

    initial begin
        // 1. Reset
        sys_rst_n = 0;
        tim_psel = 0;
        tim_penable = 0;
        tim_pwrite = 0;
        tim_paddr = 0;
        tim_pwdata = 0;
        tim_pstrb = 0;
        dbg_mode = 0;
        err_count = 0;
        
        #20;
        sys_rst_n = 1;
        #20;
        
        // ====================================================================
        // TEST PHASE 1: FSM Aborted Transaction (Edge Case Coverage)
        // ====================================================================
        $display("[%0t] Phase 1: APB Aborted Transaction Test", $time);
        apb_aborted_trans();
        
        // ====================================================================
        // TEST PHASE 2: Register Access & Byte Enable (WSTRB) Combinations
        // ====================================================================
        $display("[%0t] Phase 2: Register byte access (WSTRB) & Read Check", $time);
        
        // TCR
        apb_write_strobe(12'h000, 32'h0000_0100, 4'b0010); // set div_val = 1
        apb_write_strobe(12'h000, 32'h0000_0002, 4'b0001); // set div_en = 1
        apb_read_check(12'h000, 32'h0000_0102, rdata);
        
        // TDR0
        apb_write_strobe(12'h004, 32'h11223344, 4'b0001);
        apb_write_strobe(12'h004, 32'hAABBCCDD, 4'b0010);
        apb_write_strobe(12'h004, 32'h11223344, 4'b0100);
        apb_write_strobe(12'h004, 32'hAABBCCDD, 4'b1000);
        apb_read_check(12'h004, 32'hAA22CC44, rdata); // combination of writes above
        
        // TDR1
        apb_write_strobe(12'h008, 32'h11223344, 4'b0001);
        apb_write_strobe(12'h008, 32'hAABBCCDD, 4'b0010);
        apb_write_strobe(12'h008, 32'h11223344, 4'b0100);
        apb_write_strobe(12'h008, 32'hAABBCCDD, 4'b1000);
        apb_read_check(12'h008, 32'hAA22CC44, rdata);
        
        // TCMP0
        apb_write_strobe(12'h00C, 32'h11223344, 4'b0001);
        apb_write_strobe(12'h00C, 32'hAABBCCDD, 4'b0010);
        apb_write_strobe(12'h00C, 32'h11223344, 4'b0100);
        apb_write_strobe(12'h00C, 32'hAABBCCDD, 4'b1000);
        apb_read_check(12'h00C, 32'hAA22CC44, rdata);
        
        // TCMP1
        apb_write_strobe(12'h010, 32'h11223344, 4'b0001);
        apb_write_strobe(12'h010, 32'hAABBCCDD, 4'b0010);
        apb_write_strobe(12'h010, 32'h11223344, 4'b0100);
        apb_write_strobe(12'h010, 32'hAABBCCDD, 4'b1000);
        apb_read_check(12'h010, 32'hAA22CC44, rdata);
        
        // TIER
        apb_write_strobe(12'h014, 32'h0000_0001, 4'b0001);
        apb_read_check(12'h014, 32'h0000_0001, rdata);
        // Coverage point: pstrb[0] = 0 for TIER should not update
        apb_write_strobe(12'h014, 32'h0000_0000, 4'b0010);
        apb_read_check(12'h014, 32'h0000_0001, rdata);
        
        // TISR (Write 1 to clear, write 0 has no effect)
        apb_write_strobe(12'h018, 32'h0000_0000, 4'b0001); // 0 no effect
        apb_write_strobe(12'h018, 32'h0000_0001, 4'b0001); // Clear
        // Coverage point: pstrb[0] = 0 for TISR
        apb_write_strobe(12'h018, 32'h0000_0001, 4'b0010); 
        apb_read_check(12'h018, 32'h0000_0000, rdata);
        
        // THCSR
        apb_write_strobe(12'h01C, 32'h0000_0001, 4'b0001);
        apb_read_check(12'h01C, 32'h0000_0001, rdata); // halt_ack = 0, halt_reg = 1
        // Coverage point: pstrb[0] = 0 for THCSR
        apb_write_strobe(12'h01C, 32'h0000_0000, 4'b0010);
        apb_read_check(12'h01C, 32'h0000_0001, rdata);
        apb_write_strobe(12'h01C, 32'h0000_0000, 4'b0001);
        
        // Invalid Addr Write/Read Check
        apb_write_check_slverr(12'h100, 32'hDEADBEEF);
        apb_read_check(12'h100, 32'h0, rdata);

        // ====================================================================
        // TEST PHASE 3: Error Conditions (APB SLVERR)
        // ====================================================================
        $display("[%0t] Phase 3: Error Conditions Tests", $time);
        
        // Error 1: write div_val > 8
        apb_write_check_slverr(12'h000, 32'h0000_0900);
        
        // Start timer
        apb_write(12'h000, 32'h0000_0101); // div_val=1, timer_en=1
        
        // Error 2: write div_val while running
        apb_write_check_slverr(12'h000, 32'h0000_0201);
        
        // Error 3: write div_en while running
        apb_write_check_slverr(12'h000, 32'h0000_0103);
        
        // Stop timer
        apb_write(12'h000, 32'h0000_0000);
        
        // ====================================================================
        // TEST PHASE 4: Prescaler Control
        // ====================================================================
        $display("[%0t] Phase 4: Prescaler Test (div_val loops)", $time);
        
        for (i = 0; i <= 8; i = i + 1) begin
            apb_write(12'h000, 32'h0000_0000); // stop
            apb_write(12'h000, (i << 8) | 32'h2); // div_val = i, div_en = 1
            apb_write(12'h000, (i << 8) | 32'h3); // start
            #(10 * (1 << i)); // wait proportionally
        end
        apb_write(12'h000, 32'h0000_0000); // stop

        // ====================================================================
        // TEST PHASE 5: TDR Overwrite & Clear on timer_en 1->0
        // ====================================================================
        $display("[%0t] Phase 5: Overwrite Counter & Hardware Clear", $time);
        
        apb_write(12'h000, 32'h0000_0001); // div_en = 0, timer_en = 1
        #50;
        apb_write(12'h004, 32'h0000_00AA); // Write TDR0 while running (Coverage point)
        apb_write(12'h008, 32'h0000_00BB); // Write TDR1 while running (Coverage point)
        #50;
        apb_write(12'h000, 32'h0000_0000); // timer_en = 0 (Hits timer_en_fall)
        #20;
        apb_read_check(12'h004, 32'h0, rdata); // verify cleared to 0
        apb_read_check(12'h008, 32'h0, rdata); // verify cleared to 0
        
        // ====================================================================
        // TEST PHASE 6: Interrupt Generation and Concurrent Clear
        // ====================================================================
        $display("[%0t] Phase 6: Interrupt Generation", $time);
        
        // Reset counter
        apb_write(12'h004, 32'h0);
        apb_write(12'h008, 32'h0);
        
        // Set TCMP = 10
        apb_write(12'h00C, 32'd10);
        apb_write(12'h010, 32'h0);
        
        // Enable Int
        apb_write(12'h014, 32'h1);
        
        // Start Timer
        apb_write(12'h000, 32'h1);
        
        // Wait for cnt to reach 6, then launch APB clear request. 
        // This lands the write_en exactly at cnt=10 to overlap with int_set.
        wait (u_dut.u_timer_core.cnt == 64'd6);
        apb_write_strobe(12'h018, 32'h1, 4'b0001);
        
        // Now let it count to 5 and generate real interrupt cleanly
        apb_write(12'h000, 32'h0); // Stop
        apb_write(12'h004, 32'h0); // Reset
        apb_write(12'h00C, 32'd5); // TCMP = 5
        apb_write(12'h000, 32'h1); // Start
        
        wait(tim_int == 1);
        #20;
        apb_write(12'h018, 32'h1); // Clear int
        #20;
        if (tim_int == 1) begin
            $display("ERROR at %0t: Interrupt did not clear", $time);
            err_count = err_count + 1;
        end
        
        // Disable interrupt
        apb_write(12'h014, 32'h0);
        #20;

        // ====================================================================
        // TEST PHASE 7: Halt Mode (Debug)
        // ====================================================================
        $display("[%0t] Phase 7: Halt Mode (Debug) Test", $time);
        
        apb_write(12'h000, 32'h0); // Stop
        apb_write(12'h004, 32'h0); // Reset
        
        dbg_mode = 1;
        apb_write(12'h01C, 32'h1); // Request halt
        #20;
        apb_read_check(12'h01C, 32'h0000_0003, rdata); // halt_ack should be 1 now, halt_reg = 1 => 0x3
        
        apb_write(12'h000, 32'h1); // Try to start (Should be frozen)
        #100;
        apb_read_check(12'h004, 32'h0, rdata); // Counter should still be 0
        
        apb_write(12'h01C, 32'h0); // Clear halt (Should resume)
        #100;
        
        dbg_mode = 0;
        
        // ====================================================================
        // END OF TEST
        // ====================================================================
        if (err_count == 0) begin
            $display("========================================");
            $display("[%0t] ALL TESTS COMPLETED SUCCESSFULLY!", $time);
            $display("========================================");
        end else begin
            $display("========================================");
            $display("[%0t] TEST FAILED WITH %0d ERRORS!", $time, err_count);
            $display("========================================");
        end
        $finish;
    end

endmodule
