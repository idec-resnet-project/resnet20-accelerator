# 50 MHz (20 ns) OOC 제약. 지혜 v0.6의 50 MHz OOC P&R과 같은 조건으로 비교하기 위한 별도 제약이다.
create_clock -name clk -period 20.000 [get_ports s_axi_aclk]
