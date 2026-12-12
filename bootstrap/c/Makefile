CC ?= cc
ATSFLAGS := -D_ATS_CCOMP_HEADER_NONE_ -D_ATS_CCOMP_EXCEPTION_NONE_ -D_ATS_CCOMP_PRELUDE_NONE_ -D_ATS_CCOMP_RUNTIME_NONE_ -include _bats_native_runtime.h -I_bats_native_stubs

./bats_modules/%_debug.o: ./bats_modules/%.c
	$(CC) -c -o $@ $< -g -O1 $(ATSFLAGS)

%_debug.o: %.c
	$(CC) -c -o $@ $< -g -O0 $(ATSFLAGS)

%_release.o: %.c
	$(CC) -c -o $@ $< -O2 $(ATSFLAGS)

SRCS := $(shell find . -name '*_dats.c') _bats_native_runtime.c
DEBUG_OBJS := $(SRCS:.c=_debug.o)
RELEASE_OBJS := $(SRCS:.c=_release.o)

# The entry and the runtime are linked; the modules come from an archive, which links only
# those the entry reaches, so the C of a module that no longer exists is left out (bats#790)
LINKED := _bats_entry_% _bats_native_runtime_%

all: debug/bats release/bats

debug/bats: $(DEBUG_OBJS)
	mkdir -p debug
	rm -f debug/modules.a
	$(AR) rcs debug/modules.a $(filter-out $(LINKED),$^)
	$(CC) -o $@ $(filter $(LINKED),$^) debug/modules.a -g -O0

release/bats: $(RELEASE_OBJS)
	mkdir -p release
	rm -f release/modules.a
	$(AR) rcs release/modules.a $(filter-out $(LINKED),$^)
	$(CC) -o $@ $(filter $(LINKED),$^) release/modules.a -O2

PREFIX ?= $(HOME)/.bats

install: release/bats
	mkdir -p $(PREFIX)/bin
	cp release/bats $(PREFIX)/bin/bats.new
	mv -f $(PREFIX)/bin/bats.new $(PREFIX)/bin/bats

clean:
	rm -f *.o
	rm -rf debug release
