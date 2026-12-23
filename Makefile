ENGINE_DIR     := packages/engine
QR_DIR         := packages/qr
TOURNAMENT_DIR := packages/tournament
LICHESS_DIR    := packages/lichess
CLOUDFLARE_DIR := packages/cloudflare
TRAIN_DIR      := packages/train
ENGINE_BIN     := $(ENGINE_DIR)/build/t1n1
QR_OUT_DIR     := dist/qr

.PHONY: all build size qr decode-qr tournament lichess lichess-check cloudflare-deploy tune-build train-build test verify-e2e clean

all: build qr

build:
	$(MAKE) -C $(ENGINE_DIR) all

size:
	$(MAKE) -C $(ENGINE_DIR) size

qr: build
	node $(QR_DIR)/src/qr.mjs export $(ENGINE_BIN) $(QR_OUT_DIR)

decode-qr:
	node $(QR_DIR)/src/qr.mjs decode $(QR_OUT_DIR)/t1n1.png $(QR_OUT_DIR)/t1n1-decoded

tournament: build
	npm --prefix $(TOURNAMENT_DIR) start

lichess: build
	node $(LICHESS_DIR)/src/cli.mjs

lichess-check: build
	node $(LICHESS_DIR)/src/cli.mjs --check

# Builds the container image with Docker and deploys the Worker (needs `wrangler login`).
# Depends on qr so /qr always encodes the engine the container ships.
cloudflare-deploy: qr
	npm --prefix $(CLOUDFLARE_DIR) ci --no-audit --no-fund
	npm --prefix $(CLOUDFLARE_DIR) run deploy

tune-build:
	$(MAKE) -C $(ENGINE_DIR) tune

train-build:
	$(MAKE) -C $(TRAIN_DIR) build

test:
	$(MAKE) -C $(ENGINE_DIR) test
	npm --prefix $(TOURNAMENT_DIR) test
	npm --prefix $(LICHESS_DIR) test
	$(MAKE) -C $(TRAIN_DIR) test

verify-e2e: build qr decode-qr
	@cmp -s $(ENGINE_BIN) $(QR_OUT_DIR)/t1n1-decoded && echo "E2E: decoded ELF is byte-for-byte identical to $(ENGINE_BIN)"
	@printf "uci\nisready\nposition startpos\ngo movetime 50\nquit\n" | ./$(QR_OUT_DIR)/t1n1-decoded | grep -q "^bestmove " \
		&& echo "E2E: QR-decoded ELF executed and returned a legal UCI bestmove!"

clean:
	$(MAKE) -C $(ENGINE_DIR) clean
	$(MAKE) -C $(TRAIN_DIR) clean
	rm -rf dist
