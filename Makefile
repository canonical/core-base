# dir that contans the filesystem that must be checked
TESTDIR ?= "prime/"
CODENAME:="$(shell . /etc/os-release; echo "$$VERSION_CODENAME")"

.PHONY: all
all: check
	# nothing

.PHONY: install
install:
	set -ex; if [ -z "$(DESTDIR)" ]; then \
		echo "no DESTDIR set"; \
		exit 1; \
	fi
	rm -rf $(DESTDIR)
	cp -a $(CRAFT_STAGE)/base $(DESTDIR)

	# copy static files verbatim
	/bin/cp -a static/* $(DESTDIR)
	# git only tracks the executable bit, so the modes of the copied
	# static files depend on the umask used for the checkout. Normalize
	# them to what git records to keep the build reproducible. Top-level
	# dot entries are skipped as the static/* glob above does not copy them.
	find static -mindepth 1 -path 'static/.*' -prune -o -type d -printf '%P\0' | (cd $(DESTDIR) && xargs -0r chmod 0755)
	find static -path 'static/.*' -prune -o -type f -perm /111 -printf '%P\0' | (cd $(DESTDIR) && xargs -0r chmod 0755)
	find static -path 'static/.*' -prune -o -type f ! -perm /111 -printf '%P\0' | (cd $(DESTDIR) && xargs -0r chmod 0644)

	# since recently we're also missing some /dev files that might be
	# useful during build - make sure they're there
	mkdir -p $(DESTDIR)/dev
	[ -e $(DESTDIR)/dev/null ] || mknod -m 666 $(DESTDIR)/dev/null c 1 3
	[ -e $(DESTDIR)/dev/zero ] || mknod -m 666 $(DESTDIR)/dev/zero c 1 5
	[ -e $(DESTDIR)/dev/random ] || mknod -m 666 $(DESTDIR)/dev/random c 1 8
	[ -e $(DESTDIR)/dev/urandom ] || \
		mknod -m 666 $(DESTDIR)/dev/urandom c 1 9

	# create a symlink from /usr/bin to /bin, we need
	# this for the hooks to work properly
	if ! [ -e $(DESTDIR)/bin ]; then \
		ln -sf usr/bin $(DESTDIR)/bin; \
	fi

	# symlink bash to sh if not already present, otherwise we wont be able
	# to run the hooks, this has not been done for us by the chisel slices
	# as you may choose your own /bin/sh implementation
	if ! [ -e $(DESTDIR)/bin/sh ]; then \
		ln -sf bash $(DESTDIR)/bin/sh; \
	fi

	# create install-data for hooks
	mkdir -p $(DESTDIR)/install-data

	set -eux;						\
	export SNAP_BUILD_VARIANT="";				\
	. "$$CRAFT_STAGE"/build-env;			\
	for f in ./hooks/[0-9]*.chroot; do			\
		base="$$(basename "$${f}")";			\
		cp -a "$${f}" $(DESTDIR)/install-data/;		\
		chroot $(DESTDIR) "/install-data/$${base}";	\
		rm "$(DESTDIR)/install-data/$${base}";		\
	done
	rm -rf $(DESTDIR)/install-data

	set -eux;						\
	export SNAP_BUILD_VARIANT="";				\
	. "$$CRAFT_STAGE"/build-env;			\
	for f in ./hooks-build/[0-9]*.build; do			\
		"$$f" $(DESTDIR);				\
	done

	# remove the auth file again
	rm -f $(DESTDIR)/etc/apt/auth.conf.d/01-fips.conf

	# see https://github.com/systemd/systemd/blob/v247/src/shared/clock-util.c#L145
	touch $(DESTDIR)/usr/lib/clock-epoch

	# Create a copy of the original manifest.wall before reconciliation
	# to keep for SBOM purposes. In the eyes of SBOM these files and cve's are
	# still present.
	cp "$(DESTDIR)/var/lib/chisel/manifest.wall" "$(DESTDIR)/var/lib/chisel/manifest.wall.sbom"

	# Hooks can remove files that were pulled in by chisel dependencies.
	# Reconcile manifest.wall so it reflects the final rootfs contents.
	python3 ./tools/refresh-manifest.py "$(DESTDIR)" --exclude-python

.PHONY: check
check:
	# exclude "useless cat" from checks, while useless they also make
	# some code more readable
	shellcheck -e SC2002 hooks/*

.PHONY: test
test:
	# run tests - each hook should have a matching ".test" file
	set -ex; if [ ! -d $(TESTDIR) ]; then \
		echo "no $(TESTDIR) found, please build the tree first "; \
		exit 1; \
	fi
	set -ex; for f in $$(pwd)/hook-tests/[0-9]*.test; do \
			if !(cd $(TESTDIR) && $$f); then \
				exit 1; \
			fi; \
	done

# Display a report of files that are (still) present in /etc
.PHONY: etc-report
etc-report:
	cd stage && find etc/
	echo "Amount of cruft in /etc left: `find stage/etc/ | wc -l`"

