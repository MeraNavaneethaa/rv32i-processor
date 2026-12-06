# RV32I processor - build / simulate / regression
#
#   make test                 run every program, print PASS/FAIL
#   make run PROG=sort        run one program (build/<prog>.log style output)
#   make run PROG=fib ARGS=+TRACE      ... with a per-instruction trace
#   make wave PROG=test_all   open the waveform in GTKWave
#   make clean
#
# Needs: iverilog + vvp (Icarus Verilog >= 10), python3, optionally gtkwave.

PROGS   := test_all fib sort trap trap_misaligned
PROG    ?= test_all
ARGS    ?=

RTL     := rtl/alu.v rtl/branch_unit.v rtl/control.v rtl/imm_gen.v \
           rtl/memories.v rtl/regfile.v rtl/rv32i_core.v rtl/rv32i_top.v
IVFLAGS := -g2005 -Wall -Irtl

.PHONY: all test run wave clean
all: test

build:
	mkdir -p build

build/sim: $(RTL) tb/tb_rv32i.v rtl/rv32i_defs.vh | build
	iverilog $(IVFLAGS) -o $@ $(RTL) tb/tb_rv32i.v

# one rule produces both the program image and the golden results
build/%.hex build/%.exp: programs/%.s tools/rvasm.py | build
	python3 tools/rvasm.py $< -o build/$*.hex --exp build/$*.exp

run: build/sim build/$(PROG).hex build/$(PROG).exp
	vvp build/sim +HEX=build/$(PROG).hex +EXP=build/$(PROG).exp +VCD=build/$(PROG).vcd $(ARGS)

test: build/sim $(foreach p,$(PROGS),build/$(p).hex)
	@fail=0; \
	for p in $(PROGS); do \
	  vvp build/sim +HEX=build/$$p.hex +EXP=build/$$p.exp +VCD=build/$$p.vcd > build/$$p.log 2>&1; \
	  if grep -q "RESULT: PASS" build/$$p.log; then echo "PASS  $$p"; \
	  else echo "FAIL  $$p   (see build/$$p.log)"; fail=1; fi; \
	done; exit $$fail

wave: build/$(PROG).vcd
	gtkwave build/$(PROG).vcd &

build/$(PROG).vcd:
	$(MAKE) run PROG=$(PROG)

clean:
	rm -rf build
