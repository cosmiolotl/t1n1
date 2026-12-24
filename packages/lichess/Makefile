ENGINE  := ../engine
PATCH   := engine/position-fen.patch
TREE    := build/engine
BIN     := build/t1n1-lichess
SOURCES := $(ENGINE)/Makefile $(wildcard $(addprefix $(ENGINE)/,src/* compress/*.* linker/*))

.PHONY: all tree clean

all: $(BIN)
	@echo "$<: $$(wc -c < $<) bytes"

tree: $(TREE)/.patched

$(TREE)/.patched: Makefile $(PATCH) $(SOURCES)
	rm -rf $(TREE) $(BIN)
	mkdir -p $(TREE)
	cp -R $(addprefix $(ENGINE)/,Makefile src compress linker) $(TREE)
	patch -d $(TREE) -p1 --fuzz=0 --forward < $(PATCH)
	touch $@

# intentionally exceeds 2953 byte limit due to lichess patch

$(BIN): $(TREE)/.patched
	$(MAKE) -C $(TREE) compressed BUILD=build LIMIT=99999 > /dev/null
	cp $(TREE)/build/t1n1 $@

clean:
	rm -rf build
