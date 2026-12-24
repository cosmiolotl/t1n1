ifeq ($(origin CC),default)
CC      := gcc
endif
PYTHON  ?= python3
BUILD   ?= build
PARAMS  ?= src/params.h
LIMIT   ?= 2953

SRCS    := src/sys.c src/chess.c src/engine.c src/uci.c src/movegen.S
HDRS    := src/sys.h src/chess.h src/engine.h src/eval.h src/params.h $(PARAMS)

# Fixed address: absolute operands compress better.
GLOBALS ?= 0x410000

ifneq ($(abspath $(PARAMS)),$(abspath src/params.h))
PARAMS_FLAG := -DT1N1_PARAMS='"$(abspath $(PARAMS))"'
endif

# -falign-*=1: no NOP padding.
CFLAGS  := -std=c11 -Wall -Wextra -Os -flto \
           -ffreestanding -nostdlib -fno-pic -fno-pie \
           -fno-asynchronous-unwind-tables -fno-unwind-tables \
           -fno-stack-protector -fcf-protection=none -mno-sse \
           -ffunction-sections -fdata-sections -fno-ident \
           -fno-tree-loop-distribute-patterns \
           -falign-functions=1 -falign-jumps=1 -falign-loops=1 -falign-labels=1 \
           -malign-data=abi -fno-ipa-icf -fno-ipa-sra -fno-schedule-insns2 \
           -fno-jump-tables -fno-if-conversion -fno-tree-tail-merge \
           -DT1N1_GLOBALS=$(GLOBALS) $(PARAMS_FLAG)
		   
# Found by trial: smallest compressed ELF.
SIZE_FLAGS := -fira-algorithm=priority -fno-tree-sra -fno-code-hoisting \
              -fno-ipa-ra -fno-ipa-cp -fno-expensive-optimizations \
              -fno-tree-dominator-opts -fno-tree-fre -fno-tree-sink
LDFLAGS := -no-pie -static -Wl,-T,linker/payload.ld -Wl,--gc-sections \
           -Wl,--defsym=T1N1_GLOBALS=$(GLOBALS) \
           -Wl,--build-id=none -Wl,--no-warn-rwx-segments

.PHONY: all raw compressed tune size test test-fen disasm clean

all: raw compressed

raw: $(BUILD)/t1n1-raw
compressed: $(BUILD)/t1n1

$(BUILD):
	mkdir -p $@

$(BUILD)/payload.elf: Makefile $(SRCS) $(HDRS) linker/payload.ld | $(BUILD)
	$(CC) $(CFLAGS) $(SIZE_FLAGS) $(SRCS) $(LDFLAGS) -o $@

$(BUILD)/payload.bin: $(BUILD)/payload.elf
	objcopy -O binary $< $@

$(BUILD)/t1n1-raw: $(BUILD)/payload.bin compress/pack.py compress/raw.S compress/elf.inc linker/image.ld
	$(PYTHON) compress/pack.py raw --elf $(BUILD)/payload.elf --bin $< -o $@

$(BUILD)/t1n1: $(BUILD)/payload.bin compress/pack.py compress/cm.py compress/stub.S compress/elf.inc linker/image.ld
	$(PYTHON) compress/pack.py packed --elf $(BUILD)/payload.elf --bin $< -o $@ --limit $(LIMIT)

$(BUILD)/t1n1-debug: Makefile $(SRCS) $(HDRS) linker/payload.ld compress/pack.py compress/raw.S | $(BUILD)
	$(CC) $(CFLAGS) $(SIZE_FLAGS) -DT1N1_PERFT $(SRCS) $(LDFLAGS) -o $(BUILD)/debug.elf
	objcopy -O binary $(BUILD)/debug.elf $(BUILD)/debug.bin
	$(PYTHON) compress/pack.py raw --elf $(BUILD)/debug.elf --bin $(BUILD)/debug.bin -o $@

TUNE_CFLAGS := $(filter-out -Os,$(CFLAGS)) -O2 -DT1N1_TUNE -DT1N1_PERFT

$(BUILD)/t1n1-tune: Makefile $(SRCS) $(HDRS) linker/payload.ld compress/pack.py compress/raw.S | $(BUILD)
	$(CC) $(TUNE_CFLAGS) $(SRCS) $(LDFLAGS) -o $(BUILD)/tune.elf
	objcopy -O binary $(BUILD)/tune.elf $(BUILD)/tune.bin
	$(PYTHON) compress/pack.py raw --elf $(BUILD)/tune.elf --bin $(BUILD)/tune.bin -o $@

tune: $(BUILD)/t1n1-tune

size: all
	@$(PYTHON) compress/pack.py size --build $(BUILD)

test: all $(BUILD)/t1n1-debug $(BUILD)/t1n1-tune
	T1N1_BUILD=$(BUILD) $(PYTHON) test/test_engine.py

# position fen runs on the lichess patched copy.
FEN_TESTS := TestUCI TestMoveGeneration TestCastling TestEnPassant TestPromotion \
             TestChecksAndPins TestGameEnd TestSelfPlay TestSearch TestTuneBuild \
             TestHostBuild
FEN_BUILD := $(abspath $(BUILD))/fen

test-fen:
	$(MAKE) -C ../lichess tree
	$(MAKE) -C ../lichess/build/engine BUILD=$(FEN_BUILD) PARAMS=$(abspath $(PARAMS)) LIMIT=99999 \
		all $(FEN_BUILD)/t1n1-debug $(FEN_BUILD)/t1n1-tune
	T1N1_BUILD=$(FEN_BUILD) $(PYTHON) test/test_engine.py $(FEN_TESTS)

disasm: $(BUILD)/payload.elf
	objdump -d --no-show-raw-insn -M intel $<

clean:
	rm -rf $(BUILD)
