ZIPDIR=Spoons
SRCDIR=Source
SOURCES := $(wildcard $(SRCDIR)/*.spoon)
SPOONS := $(patsubst $(SRCDIR)/%, $(ZIPDIR)/%.zip, $(SOURCES))
ZIP=/usr/bin/zip

# Modules shared by the grid switchers. ChromeProfileSwitcher.spoon holds the original; the
# other Spoons carry byte-identical copies, because every Spoon ships as its own zip.
SHARED := grid.lua selector.lua address.lua
SHARED_SRC := $(SRCDIR)/ChromeProfileSwitcher.spoon
SHARED_DEST := $(SRCDIR)/AppLauncherSwitcher.spoon $(SRCDIR)/AppWindowSwitcher.spoon

all: check-shared $(SPOONS)

clean:
	rm -f $(ZIPDIR)/*.zip

# Copy the shared modules from ChromeProfileSwitcher into the other switchers.
sync-shared:
	@for d in $(SHARED_DEST); do \
		for f in $(SHARED); do cp $(SHARED_SRC)/$$f $$d/$$f; done; \
	done
	@echo "shared modules synced from $(SHARED_SRC)"

# Fail if any copy of a shared module differs from ChromeProfileSwitcher's.
check-shared:
	@status=0; \
	for d in $(SHARED_DEST); do \
		for f in $(SHARED); do \
			cmp -s $(SHARED_SRC)/$$f $$d/$$f || { echo "drift: $$d/$$f differs from $(SHARED_SRC)/$$f (run 'make sync-shared')"; status=1; }; \
		done; \
	done; \
	[ $$status -eq 0 ] && echo "shared modules in sync"; \
	exit $$status

# Unit tests for the pure modules (needs busted).
test:
	cd $(SHARED_SRC) && busted

$(ZIPDIR)/%.zip: $(SRCDIR)/%
	rm -f $@
	cd $(SRCDIR) ; $(ZIP) -9 -r ../$@ $(patsubst $(SRCDIR)/%, %, $<)

.PHONY: all clean sync-shared check-shared test
