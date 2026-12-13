# prep.sh passes CC, CROSS_COMPILE, PREFIX, DESTDIR, SYSROOT, TARGET, DEB_ARCH.
CFLAGS ?= -O2 -Wall -Wextra
PREFIX ?= /usr/local

all: hello

hello: hello.c
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $<

install: hello
	install -D -m 755 hello $(DESTDIR)$(PREFIX)/bin/hello

clean:
	rm -f hello

.PHONY: all install clean
