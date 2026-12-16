# LIF-16 tests: plain Verilog, run with Icarus Verilog (no cocotb, no Python).
#
#   make                  RTL simulation, tests 1-15
#   make GATES=yes        the same tests on the gate-level netlist (test 16);
#                         the GL test action copies it in as gate_level_netlist.v
#   make workload         the six measurement workloads (5/25/100% activity,
#                         clock gating on and off); add GATES=yes for the netlist
#                         and VCD=1 to dump a VCD of each for power analysis
#
# Results go to results.xml; `make` fails if any test fails.

SRC_DIR         = ../src
PROJECT_SOURCES = project.v lif16_ctrl.v lif16_neuron.v lif16_arbiter.v

ifneq ($(GATES),yes)

# RTL simulation: the clock-gate wrapper is replaced by its behavioural model
SIM_BUILD = sim_build/rtl
DEFINES   =
DUT       = $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES)) lif16_clkgate_model.v

else

# Gate-level simulation with the PDK's functional cell models
SIM_BUILD = sim_build/gl
DEFINES   = -DGL_TEST -DFUNCTIONAL -DUSE_POWER_PINS -DSIM -DUNIT_DELAY=\#1
DUT       = $(PDK_ROOT)/sky130A/libs.ref/sky130_fd_sc_hd/verilog/primitives.v \
            $(PDK_ROOT)/sky130A/libs.ref/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v \
            gate_level_netlist.v

endif

# The testbench files come first so their `timescale applies to the design too
TB = tb.v lif16_model.v

IVERILOG = iverilog -g2012 -I$(SRC_DIR)

all:
	mkdir -p $(SIM_BUILD)
	$(IVERILOG) -o $(SIM_BUILD)/tb.vvp -s tb $(DEFINES) $(TB) $(DUT)
	vvp -n $(SIM_BUILD)/tb.vvp -fst
	@test -f results.xml
	@! grep -q -E '<(failure|error)' results.xml

ACTIVITIES = 5 25 100

workload:
	mkdir -p $(SIM_BUILD)
	$(IVERILOG) -o $(SIM_BUILD)/workload.vvp -s tb -DWORKLOAD $(DEFINES) $(TB) $(DUT)
	@for a in $(ACTIVITIES); do for g in 1 0; do \
	  vvp -n $(SIM_BUILD)/workload.vvp +activity=$$a +gate=$$g $(if $(VCD),+vcd,) | grep WORKLOAD; \
	done; done

# trace.csv: the first 4000 clocks of the 25% workload (inputs, spikes, V of every neuron)
trace:
	mkdir -p $(SIM_BUILD)
	$(IVERILOG) -o $(SIM_BUILD)/workload.vvp -s tb -DWORKLOAD $(DEFINES) $(TB) $(DUT)
	vvp -n $(SIM_BUILD)/workload.vvp +activity=25 +gate=1 +trace | grep WORKLOAD

clean:
	rm -rf sim_build results.xml tb.fst tb.vcd workload_*.vcd trace.csv

.PHONY: all workload trace clean
