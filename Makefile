.POSIX:
CC ?= cc
PKG_CONFIG ?= pkg-config
VERSION ?= $(shell tr -d '\r\n' < VERSION)
CFLAGS ?= -O2 -Wall -Wextra
PAPPL_CFLAGS = $(shell $(PKG_CONFIG) --cflags pappl)
PAPPL_LIBS = $(shell $(PKG_CONFIG) --static --libs pappl)

all: hp-m1132-printer-app
hp-m1132-printer-app: src/hp_m1132_printer_app.c src/m1132_options.c src/m1132_options.h src/raw_uri.c src/raw_uri.h src/write_all.c src/write_all.h src/smb.h src/smb.c src/smb_keychain.c
	$(CC) -DVERSION=\"$(VERSION)\" -Isrc $(PAPPL_CFLAGS) $(CFLAGS) -o $@ src/hp_m1132_printer_app.c src/m1132_options.c src/raw_uri.c src/write_all.c src/smb.c src/smb_keychain.c -framework Security -framework CoreFoundation $(LDFLAGS) $(PAPPL_LIBS) -lm

test: tests/test_options tests/test_raw_uri tests/test_write_all tests/test_smb tests/fake_backend api-contract
	./tests/test_options
	./tests/test_raw_uri
	./tests/test_write_all
	./tests/test_smb
	python3 tests/test_smb_setup.py
	bash ./tests/test_setup_source.sh

api-contract:
	$(CC) -std=c99 -D_DEFAULT_SOURCE -D_POSIX_C_SOURCE=200809L -Itests/pappl14_stub -Isrc -Wall -Wextra -Werror -Werror=incompatible-pointer-types -fsyntax-only src/hp_m1132_printer_app.c

tests/test_options: tests/test_options.c src/m1132_options.c src/m1132_options.h
	$(CC) -Isrc -Wall -Wextra -Werror -o $@ src/m1132_options.c tests/test_options.c

tests/test_write_all: tests/test_write_all.c src/write_all.c src/write_all.h
	$(CC) -Isrc -Wall -Wextra -Werror -o $@ src/write_all.c tests/test_write_all.c

tests/test_raw_uri: tests/test_raw_uri.c src/raw_uri.c src/raw_uri.h
	$(CC) -Isrc -Wall -Wextra -Werror -o $@ src/raw_uri.c tests/test_raw_uri.c

tests/fake_backend: tests/fake_backend.c
	$(CC) -Wall -Wextra -Werror -o $@ tests/fake_backend.c

tests/test_smb: src/smb.c src/smb.h tests/test_smb.c
	$(CC) -D_DEFAULT_SOURCE -D_DARWIN_C_SOURCE -DSMB_TEST -Isrc -Wall -Wextra -Werror -o $@ src/smb.c tests/test_smb.c

clean:
	rm -f hp-m1132-printer-app tests/test_options tests/test_raw_uri tests/test_write_all tests/test_smb tests/fake_backend
