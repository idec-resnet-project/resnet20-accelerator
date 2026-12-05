// Drives the external AXI ports of the packaged accelerator. One reset per process.
#include "Vaxi_bottleneck.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

double sc_time_stamp() { return 0; } // No RTL delays: s_axi_aclk is explicitly toggled.
using Words = std::vector<uint16_t>;
static void require(bool ok, const std::string &message) {
    if (!ok) throw std::runtime_error(message);
}

class Bus {
public:
    Vaxi_bottleneck dut;
    uint64_t cycles = 0;
    Bus() {
        dut.s_axi_aclk = 0;
        dut.s_axi_aresetn = 0;
        dut.s_axi_awaddr = dut.s_axi_araddr = 0x60000000;
        dut.s_axi_awprot = dut.s_axi_arprot = 0;
        dut.s_axi_wstrb = 15;
        dut.s_axi_bready = dut.s_axi_rready = 1;
        dut.s_axi_awvalid = dut.s_axi_wvalid = dut.s_axi_arvalid = 0;
        idle_streams();
        dut.eval();
        tick(); tick();
        dut.s_axi_aresetn = 1;
        tick();
    }
    void idle_streams() {
        dut.s_axis_feature_tvalid = dut.s_axis_kernel_tvalid = dut.s_axis_bias_tvalid = 0;
        dut.s_axis_feature_tlast = dut.s_axis_kernel_tlast = dut.s_axis_bias_tlast = 0;
        dut.m_axis_output_tready = 0;
    }
    void tick() {
        dut.s_axi_aclk = 1; dut.eval();
        dut.s_axi_aclk = 0; dut.eval();
        ++cycles;
    }
    void write(uint32_t cmd) {
        idle_streams();
        dut.s_axi_arvalid = 0;
        dut.s_axi_awvalid = 1;
        dut.s_axi_wvalid = 1;
        dut.s_axi_wdata = cmd;
        for (int n=0; n<40; ++n) {
            dut.eval();
            bool aw = dut.s_axi_awvalid && dut.s_axi_awready;
            bool w = dut.s_axi_wvalid && dut.s_axi_wready;
            bool b = dut.s_axi_bvalid;
            if (b) require(dut.s_axi_bresp == 0, "AXI write response");
            tick();
            if (aw) dut.s_axi_awvalid = 0;
            if (w) dut.s_axi_wvalid = 0;
            if (b) return;
        }
        throw std::runtime_error("AXI write timeout");
    }
    int read_status() {
        dut.s_axi_arvalid = 1;
        int status = -1;
        for (int n=0; n<16; ++n) {
            dut.eval();
            bool ar = dut.s_axi_arvalid && dut.s_axi_arready;
            if (dut.s_axi_rvalid) {
                require(dut.s_axi_rresp == 0, "AXI read response");
                status = dut.s_axi_rdata >> 28;
            }
            tick();
            if (ar) dut.s_axi_arvalid = 0;
            if (status >= 0) return status;
        }
        throw std::runtime_error("AXI read timeout");
    }
};

static Words read_weights(std::ifstream &in, size_t count) {
    Words values(count);
    for (auto &v : values) {
        int lo=in.get(), hi=in.get();
        require(hi>=0 && lo>=0, "weight.bin shorter than command schedule");
        v = uint16_t(lo | hi<<8);
    }
    return values;
}

static void inference(Bus &bus, const std::string &dir, const std::string &weights_path, const std::string &commands_path) {
    std::ifstream cmd(commands_path), image(dir+"/image.hex"), ref(dir+"/reference.txt");
    std::ifstream weights(weights_path, std::ios::binary);
    require(cmd && image && weights, "missing fixture");
    auto &d=bus.dut;
    Words features;
    unsigned value;
    while (image >> std::hex >> value) {require(value<=65535,"bad input word"); features.push_back(value);}
    std::vector<double> gold;
    double val;
    while (ref>>val) gold.push_back(val);
    std::vector<int> logits;
    unsigned cfg, nf, nk, nb, no;
    size_t commands=0, kernel_total=0,bias_total=0, stalls=0;
    uint64_t start=bus.cycles;
    while (cmd>>std::hex>>cfg>>std::dec>>nf>>nk>>nb>>no) {
        if(nf) require(nf==features.size(),"input size");
        Words kernel=read_weights(weights,nk), bias=read_weights(weights,nb);
        auto command_start=bus.cycles;
        bus.write(cfg);
        size_t fi=0,ki=0,bi=0, out=0;
        unsigned held=0, wait=0;
        bool stalled=false;
        for (unsigned cycle=0;;++cycle) {
            require(cycle<5000000,"command timeout at index "+std::to_string(commands));
            d.s_axis_feature_tvalid=fi<nf;
            d.s_axis_feature_tlast=fi<nf && fi+1==nf;
            d.s_axis_feature_tdata=fi<nf ? features[fi] : 0;
            d.s_axis_kernel_tvalid=ki<nk;
            d.s_axis_kernel_tlast=ki<nk && ki+1==nk;
            d.s_axis_kernel_tdata=ki<nk ? kernel[ki] : 0;
            d.s_axis_bias_tvalid=bi<nb && cycle>=7;
            d.s_axis_bias_tlast=d.s_axis_bias_tvalid && bi+1==nb;
            d.s_axis_bias_tdata=bi<nb ? bias[bi] : 0;
            d.m_axis_output_tready=(wait==2);
            d.s_axi_arvalid=1;
            d.eval();
            unsigned sample=d.m_axis_output_tdata | d.m_axis_output_tlast<<16 | d.m_axis_output_tkeep<<17;
            if(stalled) require(d.m_axis_output_tvalid && held==sample,"stalled result changed");
            stalled=d.m_axis_output_tvalid && !d.m_axis_output_tready;
            held=sample;
            if(stalled){++wait; ++stalls;}
            if(d.m_axis_output_tvalid && d.m_axis_output_tready){
                require(out<no && d.m_axis_output_tlast==(out+1==no) && d.m_axis_output_tkeep==3,"output framing");
                logits.push_back(int16_t(d.m_axis_output_tdata)); ++out; wait=0;
            }
            fi+=d.s_axis_feature_tvalid && d.s_axis_feature_tready;
            ki+=d.s_axis_kernel_tvalid && d.s_axis_kernel_tready;
            bi+=d.s_axis_bias_tvalid && d.s_axis_bias_tready;
            int status=d.s_axi_rvalid ? int(d.s_axi_rdata>>28) : -1;
            if(d.s_axi_rvalid) require(d.s_axi_rresp==0,"AXI response");
            // End the polling request as soon as DONE is observed.
            if(status==1) d.s_axi_arvalid=0;
            bus.tick();
            require(status<0 || !(status&8),"controller error at index "+std::to_string(commands));
            if(status==1) break;
        }
        bus.idle_streams();
        require(fi==nf && ki==nk && bi==nb && out==no,"DONE before all words transferred");
        kernel_total+=ki; bias_total+=bi;
        std::cout<<"cmd "<<commands++<<" 0x"<<std::hex<<cfg<<std::dec<<" DONE f/k/b/out "<<fi<<"/"<<ki<<"/"<<bi<<"/"<<out<<" cycles="<<(bus.cycles-command_start)<<" status=1\n";
    }
    require(weights.peek()==EOF && commands==30 && logits.size()==10 && stalls==2*logits.size(),"inference framing");
    double power=0, error=0;
    for(size_t i=0;i<gold.size();++i) {
        double delta=gold[i]-logits[i]/1024.0;
        power+=gold[i]*gold[i]; error+=delta*delta;
    }
    double snr=10.0*std::log10(power/error);
    auto top=std::max_element(logits.begin(),logits.end())-logits.begin();
    auto ref_top=std::max_element(gold.begin(),gold.end())-gold.begin();
    std::cout<<"commands="<<commands<<" kernel_words="<<kernel_total<<" bias_words="<<bias_total
             <<" cycles="<<bus.cycles-start<<" output_stalls="<<stalls<<"\nraw=";
    for(auto v:logits) std::cout<<" "<<v;
    std::cout<<"\nhex="<<std::hex<<std::setfill('0');
    for(auto v:logits) std::cout<<" "<<std::setw(4)<<uint16_t(v);
    std::cout<<std::dec<<"\nSNR="<<std::fixed<<std::setprecision(2)<<snr<<" dB top1="<<top<<" reference_top1="<<ref_top<<std::endl;
    // Numeric comparisons are recorded independently by the caller.
}

int main(int argc,char **argv) {
    try {
        Bus bus;
        require(argc > 3, "usage: replay weight.bin commands.txt image_dir [...]");
        for(int i=3;i<argc;++i) {
            std::cout<<"\nrun "<<(i-2)<<" (no intervening reset)\n";
            inference(bus,argv[i],argv[1],argv[2]);
        }
        std::cout<<"RTL_TRANSPORT_COMPLETE\n";
    } catch(const std::exception &error) {std::cerr<<error.what()<<"\n";return 1;}
}


