PYTHON ?= python3
export OMP_NUM_THREADS = 1
export OPENBLAS_NUM_THREADS = 1

.PHONY: all lint test run wave tables experiments synth clean
all: lint test synth

lint:
	verilator --lint-only -Wall -Wno-DECLFILENAME -Irtl rtl/*.sv --top sr_imc_top

test:
	$(PYTHON) -m pytest -q tests

run:             ## break an array step by step and watch it recover
	cd model && $(PYTHON) demo.py

wave:            ## the same, and write build/wave.vcd
	cd model && $(PYTHON) demo.py --vcd

tables:          ## regenerate rtl/ecc_tables.svh
	$(PYTHON) model/code67.py

experiments:     ## regenerate results/, about 2 min
	cd model && $(PYTHON) experiments.py

synth:           ## about 2 min
	yosys -q syn/synth.ys && cat results/synth_stats.txt

clean:
	rm -rf build .pytest_cache && find . -name __pycache__ -exec rm -rf {} +
