`timescale 1ns/1ps
module directed;
    // Clock and reset
    bit clk = 0;
    logic nrst = 0;

    // Controller inputs
    logic cfg_enable = 0;
    logic [31:0] cfg = 0;
    logic out_enable = 0;
    logic dma_feature_valid = 0;
    logic dma_feature_last = 0;
    logic dma_kernel_valid = 0;
    logic dma_kernel_last = 0;
    logic dma_bias_valid = 0;
    logic dma_bias_last = 0;
    logic dma_result_ready = 0;

    // Controller outputs
    wire [3:0] response;
    wire fready, kready, bready;
    wire issue, mac;
    wire valid_result, last_result;

    controller pair(.clk,.nrst,.cfg,.cfg_enable,.out_enable,.dma_feature_valid,.dma_feature_last,
        .dma_kernel_valid,.dma_kernel_last,.dma_bias_valid,.dma_bias_last,.dma_result_ready,
        .cfg_response_out(response),.dma_feature_ready(fready),.dma_kernel_ready(kready),
        .dma_bias_ready(bready),.in_enable(issue),.mac_enable(mac),.dma_result_valid(valid_result),.dma_result_last(last_result));

    always #5 clk=!clk;
    task tick; @(negedge clk); endtask
    task check_resp(input logic [3:0] exp); if(response!==exp) $fatal(1,"wrong response: expected %h got %h",exp,response); endtask
    task reset_dut;
        nrst=0; {cfg_enable,out_enable,dma_feature_valid,dma_feature_last,dma_kernel_valid,dma_kernel_last,dma_bias_valid,dma_bias_last,dma_result_ready}='0;
        repeat(2) tick(); check_resp(0); nrst=1; tick();
    endtask
    task cmd(input logic [31:0] v);
        cfg=v;cfg_enable=1;tick();cfg_enable=0;tick();
    endtask
    task feature_cmd; cmd(32'h00871c01);check_resp(2);if(fready!==1) $fatal(1,"feature ready");endtask
    task features(input bit with_last);
        for(int i=0;i<192;i++)begin
            if(i%7==0)begin dma_feature_valid=0;repeat(2)tick();end
            dma_feature_valid=1;dma_feature_last=with_last&&(i==191);tick();
        end
        dma_feature_valid=0;dma_feature_last=0;
    endtask
    task params_start;
        feature_cmd();features(1);check_resp(1);cmd(32'h00c001c0);check_resp(2);
        if({kready,bready}!==2'b11)$fatal(1,"param ready");
    endtask
    // Delay core returns until every valid issue has drained. No internal state is sampled.
    task layer(input logic [31:0] word, input int kernels,biases,results, input bit abort_drain);
        cmd(word);check_resp(2);
        for(int i=0;i<kernels;i++)begin
            dma_kernel_valid=1;dma_kernel_last=(i==kernels-1);
            dma_bias_valid=i<biases;dma_bias_last=(i==biases-1);tick();
        end
        {dma_kernel_valid,dma_kernel_last,dma_bias_valid,dma_bias_last}=0;
        while(issue!==1)tick(); while(issue===1)tick(); repeat(8)tick();
        for(int i=0;i<(abort_drain?1:results);i++)begin out_enable=1;tick();out_enable=0;tick();end
        if(abort_drain)reset_dut();else begin repeat(2)tick();check_resp(word[1]?6:1);end
    endtask
    initial begin
        tick();reset_dut();cmd(32'hdeadbeef);check_resp(8);reset_dut();
        cmd(32'h03c20a50);check_resp(8);reset_dut(); // legitimate opcode, wrong row
        feature_cmd();repeat(9)tick();dma_feature_valid=1;dma_feature_last=1;tick();check_resp(10);reset_dut();
        feature_cmd();features(0);check_resp(10);reset_dut();
        feature_cmd();dma_feature_valid=1;repeat(3)tick();reset_dut();
        params_start();dma_bias_valid=1;dma_bias_last=1;tick();check_resp(10);reset_dut();
        params_start();dma_kernel_valid=1;dma_kernel_last=1;tick();check_resp(10);reset_dut();
        params_start();dma_bias_valid=1;repeat(4)tick();check_resp(10);reset_dut();
        params_start();dma_kernel_valid=1;repeat(12)tick();check_resp(10);reset_dut();
        params_start();dma_bias_valid=1;tick();reset_dut();
        params_start();
        for(int b=0;b<4;b++)begin dma_bias_valid=1;dma_bias_last=(b==3);tick();end
        dma_bias_valid=0;dma_bias_last=0;if({kready,bready}!==2'b10)$fatal(1,"bias stall");
        cmd(32'hdeadbeef); // busy command must not supersede this layer
        for(int k=0;k<12;k++)begin dma_kernel_valid=0;tick();dma_kernel_valid=1;dma_kernel_last=(k==11);tick();end
        dma_kernel_valid=0;dma_kernel_last=0;tick();check_resp(4);repeat(17)tick();reset_dut();
        feature_cmd();features(1);layer(32'h00c001c0,12,4,64,1); // reset during DRAIN
        feature_cmd();features(1);layer(32'h00c001c0,12,4,64,0);
        layer(32'h00c20b50,108,4,64,0);layer(32'h00c20a74,144,4,4,0);layer(32'h00800042,12,3,3,0);
        for(int i=0;i<2;i++)begin while(valid_result!==1)tick();dma_result_ready=1;tick();dma_result_ready=0;end
        while(valid_result!==1)tick();repeat(9)begin if({valid_result,last_result}!==2'b11)$fatal(1,"final TLAST not held");tick();end
        reset_dut();if(valid_result!==0)$fatal(1,"reset left pending result");feature_cmd();reset_dut();
        // Directly observe X and Z on an enabled output; matching unknowns are compared, not waived.
        cfg=32'h00000000;cfg[6]=1'bx;cfg_enable=1;tick();if(mac!==1'bx)$fatal(1,"missing X");reset_dut();
        cfg=32'h00000000;cfg[6]=1'bz;cfg_enable=1;tick();if(mac!==1'bz)$fatal(1,"missing Z");reset_dut();
        $display("[DIRECTED_PASS] bad_op wrong_row early_missing_last_feature_kernel_bias stalls busy_cmd reset_feature_param_run_drain_output final_stall x_z");
        $finish;
    end
    initial begin #1000000;$fatal(1,"directed timeout");end
endmodule
