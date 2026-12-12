CC ?= cc
ATSFLAGS := -D_ATS_CCOMP_HEADER_NONE_ -D_ATS_CCOMP_EXCEPTION_NONE_ -D_ATS_CCOMP_PRELUDE_NONE_ -D_ATS_CCOMP_RUNTIME_NONE_ -include _bats_native_runtime.h -I_bats_native_stubs

./bats_modules/%_debug.o: ./bats_modules/%.c
	$(CC) -c -o $@ $< -g -O1 $(ATSFLAGS)

%_debug.o: %.c
	$(CC) -c -o $@ $< -g -O0 $(ATSFLAGS)

%_release.o: %.c
	$(CC) -c -o $@ $< -O2 $(ATSFLAGS)

SRCS := \
	./_bats_entry_bats_dats.c \
	./bats_modules/argparse/src/lib_dats.c \
	./bats_modules/arith/src/lib_dats.c \
	./bats_modules/array/src/lib_dats.c \
	./bats_modules/builder/src/lib_dats.c \
	./bats_modules/env/src/lib_dats.c \
	./bats_modules/file/src/lib_dats.c \
	./bats_modules/list/src/lib_dats.c \
	./bats_modules/path/src/lib_dats.c \
	./bats_modules/process/src/lib_dats.c \
	./bats_modules/result/src/lib_dats.c \
	./bats_modules/sha256/src/lib_dats.c \
	./bats_modules/str/src/lib_dats.c \
	./bats_modules/toml/src/lib_dats.c \
	./src/_bats_built_dats.c \
	./src/_bats_inputs_dats.c \
	./src/affected_dats.c \
	./src/ats2_dats.c \
	./src/bin/bats_dats.c \
	./src/build_dats.c \
	./src/built_dats.c \
	./src/cache_dats.c \
	./src/cases_dats.c \
	./src/check_push_dats.c \
	./src/closure_dats.c \
	./src/commands_dats.c \
	./src/docs_dats.c \
	./src/emitter_dats.c \
	./src/facts_dats.c \
	./src/fixture_shards_dats.c \
	./src/fixtures_dats.c \
	./src/helpers_dats.c \
	./src/inputs_dats.c \
	./src/lexer_dats.c \
	./src/lock_dats.c \
	./src/merge_group_run_dats.c \
	./src/merge_proof_dats.c \
	./src/mutate_dats.c \
	./src/mutate_tests_dats.c \
	./src/overrides_dats.c \
	./src/pins_check_dats.c \
	./src/pins_dats.c \
	./src/prcheck_dats.c \
	./src/prcheck_tests_dats.c \
	./src/recursion_dats.c \
	./src/review_template_dats.c \
	./src/setup_dats.c \
	./src/stamp_dats.c \
	./src/validated_dats.c \
	./src/with_env_dats.c \
	_bats_native_runtime.c
DEBUG_OBJS := $(SRCS:.c=_debug.o)
RELEASE_OBJS := $(SRCS:.c=_release.o)

all: debug/bats release/bats

debug/bats: $(DEBUG_OBJS)
	mkdir -p debug
	$(CC) -o $@ $^ -g -O0

release/bats: $(RELEASE_OBJS)
	mkdir -p release
	$(CC) -o $@ $^ -O2

PREFIX ?= $(HOME)/.bats

install: release/bats
	mkdir -p $(PREFIX)/bin
	cp release/bats $(PREFIX)/bin/bats.new
	mv -f $(PREFIX)/bin/bats.new $(PREFIX)/bin/bats

clean:
	rm -f *.o
	rm -rf debug release
