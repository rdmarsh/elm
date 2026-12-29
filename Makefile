# ---------------------------------------
# Author: David Marsh <rdmarsh@gmail.com>
# ---------------------------------------
#
# This Makefile is used to generate files for elm
#   for usage: make help
#   more info: make about
#
# elm Extract LogicMonitor
# Copyright (C) 2021--2026 David Marsh rdmarsh@gmail.com
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program. If not, see <https://www.gnu.org/licenses/>.

# MAKE FLAGS
#MAKEFLAGS += -j4
EDITABLE ?= --editable

# API VERSION
# ---------------------------------------
# v3 only -- any other value is rejected (see the check further down)
apiversion ?= 3

# FILE EXTENSIONS
# ---------------------------------------
# change only if needed

JSN ?= json
J2 ?= j2
PY ?= py

# SOURCE DIR and FILENAMES
# ---------------------------------------
# change only if needed

name := elm
prog := $(name).$(PY)


cfgdir := $(HOME)/.config/logicmonitor/credentials
bindir := $(HOME)/bin
XDG_DATA_HOME ?= $(HOME)/.local/share
compdir := $(XDG_DATA_HOME)/bash-completion/completions
mandir := $(XDG_DATA_HOME)/man/man1
cmddir := _cmds
defdir := _defs
jnjdir := _jnja

# EXECUTABLE AND PROGRAM FLAGS
# ---------------------------------------
# change only if needed

CURL ?= curl
JQ ?= jq
AWK ?= awk
JINJA ?= venv/bin/jinja2
INFOPY ?= venv/bin/python3

# for testing non-required commands
GREP ?= grep
GREPFLAGS = -l

#python
PYTHON ?= python3
# Python versions elm builds with. The minimum is the oldest the pinned
# requirements accept (truststore and requests need 3.10); the maximum is the
# newest one tested: a newer Python may lack wheels for the pins (pandas 2.3 has
# none for 3.15, so pip tries to compile it and fails). Raise it after a clean
# build and `make test` pass. PYTHON_UNTESTED=1 skips the maximum. Once venv/
# exists its Python is the one checked, so PYTHON= is only needed to create it.
PYTHON_MIN := 3.10
PYTHON_MAX := 3.14

# venv location
VENV := venv

# pip for install
PIP ?= $(VENV)/bin/$(PYTHON) -m pip
PIPFLAGS = install
REQUIREMENTS = requirements.txt

# for pyinstaller
pyiworkdir := _build
pyidistdir := _dist
testbin := $(pyidistdir)/$(name)/$(name)
PYINST ?= $(VENV)/bin/pyinstaller
# --collect-all=pandas/numpy is blunt: it drags in the libraries' own test
# suites (~29M of pandas/tests + numpy/*/tests) that elm never imports. They
# are removed by the post-build prune in the _build recipe. NB: do not also
# use --exclude-module here -- --collect-all registers every test submodule as
# an explicit hidden import, which --exclude-module then drops, emitting
# thousands of spurious "ERROR: Hidden import not found" lines. The prune is
# the clean mechanism.
PYINSTFLAGS += --name $(name) --hidden-import=engine --collect-all=_cmds --collect-all=pandas --collect-all=numpy --log-level WARN --workpath $(pyiworkdir) --distpath $(pyidistdir) --noconfirm

# SWAGGER PATHS AND API VERSION
# ---------------------------------------
# do not change

lm_swagger_url := https://www.logicmonitor.com/swagger-ui-master/api-v3/dist/swagger.json

# LM REST API v2 is no longer supported. Building against it selected a
# different spec URL and emitted 'X-Version: 2', and it has not been exercised
# in a long time. Fail loudly rather than silently producing a hybrid build
# (a v3 spec sent with a v2 version header), which is what dropping the URL
# alone would have done.
ifneq ($(apiversion),3)
$(error apiversion=$(apiversion) is not supported: elm builds against LM REST API v3 only)
endif

# BUILD VARIABLES
# ---------------------------------------
# do not change

CMDSOURCES := $(wildcard $(defdir)/[A-Z]*.$(JSN))
CMDTARGETS := $(patsubst $(defdir)/%.$(JSN),$(cmddir)/%.$(PY),$(CMDSOURCES))

TSTTARGETS := $(patsubst $(defdir)/%.$(JSN),%,$(CMDSOURCES))
REQSOURCES = $(patsubst $(defdir)/%.$(JSN),%,$(shell $(GREP) $(GREPFLAGS) "\"required\":true" $(CMDSOURCES)))

NONREQTARGETS = $(filter-out ExternalApiStats $(REQSOURCES),$(TSTTARGETS))

# All output formats supported by elm
FORMATS_ALL = csv html prettyhtml jira json jsonl prettyjson xml prettyxml gfm latex md pipe rst tab tsv values raw txt api curl wget
# Formats that support -H (hide headers) and -I (show index) flags (excludes json, jsonl, prettyjson, xml, prettyxml, raw, api)
FORMATS_HDR = csv html prettyhtml jira gfm latex md pipe rst tab tsv txt
# Formats that support --head and --foot custom text (text-based table formats only)
FORMATS_TXT = jira gfm md pipe rst tab txt

# COLOUR OUTPUT
# ---------------------------------------
# do not change

NO_COLOR=\033[0m
OK_COLOR=\033[0;32m
IN_COLOR=\033[0;34m
WR_COLOR=\033[0;33m
ER_COLOR=\033[0;31m
OK_STRING=$(OK_COLOR)[OK]$(NO_COLOR)
IN_STRING=$(IN_COLOR)[INFO]$(NO_COLOR)
WR_STRING=$(WR_COLOR)[WARN]$(NO_COLOR)
ER_STRING=$(ER_COLOR)[ERROR]$(NO_COLOR)

# TARGETS
# ---------------------------------------
# do not change

# If a recipe fails part-way, delete the target it was writing. Without this a
# failed step leaves a truncated or empty file behind that is newer than its
# prerequisites, so the next make treats the garbage as up to date and builds
# on top of it (e.g. an empty _defs/commands.documented.json yields a binary
# with none of the documented commands, and no error).
.DELETE_ON_ERROR:

.PHONY: all
all: init ## Build everything except install (init, render, cfg, build)
	$(MAKE) _render _build
	@echo "$(OK_STRING) $@"

# INIT FOR COMPILE
# =======================================
# do not change
 
.PHONY: init
init: $(defdir)/commands.$(JSN) upgrade ## Check prerequisites, initialise dirs, create definition files, install jinja2-cli
	$(GREP) -m1 jinja2-cli $(REQUIREMENTS) | xargs -r $(PIP) $(PIPFLAGS)
	$(GREP) -m1 PyYAML $(REQUIREMENTS) | xargs -r $(PIP) $(PIPFLAGS)
	$(MAKE) _info
	@echo "$(OK_STRING) $@"

# Add the 'elm COMMAND --info' text to each _defs/COMMAND.json (see mkinfo.py).
# Its own make invocation, from init, so that the _render that follows sees the
# updated definition files' timestamps. mkinfo.py only rewrites files whose info
# changed, so editing one command's notes re-renders only that command.
.PHONY: _info
_info: $(defdir)/info.stamp

$(defdir)/info.stamp: $(defdir)/commands.$(JSN) mkinfo.$(PY) elm-notes.yaml swagger.documented.$(JSN) swagger.undocumented.$(JSN)
	$(INFOPY) mkinfo.$(PY)
	touch $@
	@echo "$(OK_STRING) $@"

# REQ FOR COMPILE
# =======================================
# do not change

.PHONY: PYTHON-exists CURL-exists JINJA-exists JQ-exists AWK-exists PYINST-exists
PYTHON-exists:
	@which $(PYTHON) || { echo "$(ER_STRING) $(PYTHON) not found"; exit 1; }
	@py=$(PYTHON) ; [ -x $(VENV)/bin/python3 ] && py=$(VENV)/bin/python3 ; \
	v=$$($$py -c 'import sys; print("%d.%d" % sys.version_info[:2])') ; \
	older() { [ "$$(printf '%s\n%s\n' "$$1" "$$2" | sort -t. -k1,1n -k2,2n | head -1)" = "$$1" ] && [ "$$1" != "$$2" ] ; } ; \
	if older "$$v" "$(PYTHON_MIN)" ; then \
	  echo "$(ER_STRING) $$py is Python $$v; elm needs $(PYTHON_MIN) or newer. Use e.g. make PYTHON=python$(PYTHON_MAX)" ; exit 1 ; \
	elif older "$(PYTHON_MAX)" "$$v" && [ -z "$(PYTHON_UNTESTED)" ] ; then \
	  echo "$(ER_STRING) $$py is Python $$v, newer than elm has been tested on ($(PYTHON_MAX))." ; \
	  echo "  Use: make clean && make PYTHON=python$(PYTHON_MAX)   (or PYTHON_UNTESTED=1 to try anyway)" ; exit 1 ; \
	fi
PYINST-exists: ; @which $(PYINST) || { echo "$(ER_STRING) $(PYINST) not found"; exit 1; }
CURL-exists:   ; @which $(CURL)   || { echo "$(ER_STRING) $(CURL) not found"; exit 1; }
JINJA-exists:  ; @which $(JINJA)  || { echo "$(ER_STRING) $(JINJA) not found"; exit 1; }
JQ-exists:     ; @which $(JQ)     || { echo "$(ER_STRING) $(JQ) not found"; exit 1; }
AWK-exists:    ; @which $(AWK)    || { echo "$(ER_STRING) $(AWK) not found"; exit 1; }

# REQ DIRS
# =======================================
# do not change

$(cmddir) $(defdir) $(cfgdir) $(bindir):
	mkdir -p $@
	@echo "$(OK_STRING) $@"

$(compdir) $(mandir):
	mkdir -p $@
	@echo "$(OK_STRING) $@"

# Combine the commands.*.json files into one for use by jinja later.
# The top-level all target calls make again after init so CMDTARGETS is
# populated from the freshly-created per-command definition files.

$(defdir)/commands.$(JSN): $(defdir)/commands.documented.$(JSN) $(defdir)/commands.undocumented.$(JSN) | $(defdir) JQ-exists
	$(JQ) -s '{commands: (.[0].commands + .[1].commands)}' $^ > $@
	@echo "$(OK_STRING) $@"

# The commands.*.json files are used to trigger when the individual defs
# need to be (re)built as we don't know the names of the individual def
# files at this stage and CMDSOURCES isn't populated. There's probably
# a better way to do this, but this will do for now. First jq creates
# commands.*.json from the swagger files. Second jq creates individual
# def json files from commands.*.json files

# cant split these long lines, high level magic
# https://stackoverflow.com/questions/56167046/jq-split-a-huge-json-of-array-and-save-into-file-named-with-a-value

$(defdir)/commands.documented.$(JSN): $(defdir)/swagger.$(JSN) $(MAKEFILE_LIST) | $(defdir) JQ-exists AWK-exists
	$(JQ) '{ "commands": [ .paths | to_entries[] | .key as $$path | .value | to_entries[] | select(.key == "get") | .value.operationId as $$opid | .value.operationId |= gsub("^(get|collect|fetch)";"") | { opid:$$opid, command:.value.operationId, path:$$path, summary:.value.summary, tag:.value.tags[0], options:(.value.parameters // []) } ]}' $< > $@
	$(JQ) -c '.commands[] | (.command | if type == "number" then . else tostring | gsub("[^A-Za-z0-9-_]";"+") end), .' $@ | $(AWK) 'function fn(s) { sub(/^"/,"",s); sub(/"$$/,"",s); return "$(defdir)/" s ".$(JSN)"; } NR%2{f=fn($$0); next} {print > f; close(f);} '
	@echo "$(OK_STRING) $@"

$(defdir)/commands.undocumented.$(JSN): ./swagger.undocumented.$(JSN) $(MAKEFILE_LIST) | $(defdir) JQ-exists AWK-exists
	$(JQ) '{ "commands": [ .paths | to_entries[] | .key as $$path | .value | to_entries[] | select(.key == "get") | .value.operationId as $$opid | .value.operationId |= gsub("^(get|collect|fetch)";"") | { opid:$$opid, command:.value.operationId, path:$$path, summary:.value.summary, tag:.value.tags[0], options:(.value.parameters // []) } ]}' $< > $@
	$(JQ) -c '.commands[] | (.command | if type == "number" then . else tostring | gsub("[^A-Za-z0-9-_]";"+") end), .' $@ | $(AWK) 'function fn(s) { sub(/^"/,"",s); sub(/"$$/,"",s); return "$(defdir)/" s ".$(JSN)"; } NR%2{f=fn($$0); next} {print > f; close(f);} '
	@echo "$(OK_STRING) $@"

# The documented spec is a committed snapshot (./swagger.documented.json),
# not a live download. Builds are therefore reproducible and work offline, and
# a change to the upstream spec arrives as a reviewable diff instead of
# silently altering the generated commands. Refresh it deliberately with
# 'make swagger'.
$(defdir)/swagger.$(JSN): ./swagger.documented.$(JSN) $(MAKEFILE_LIST) | $(defdir)
	cp $< $@
	@echo "$(OK_STRING) $@"

.PHONY: swagger
swagger: | CURL-exists JQ-exists ## Re-download the LM swagger spec into ./swagger.documented.json
	@echo "$(IN_STRING) fetching $(lm_swagger_url)"
	@tmp=$$(mktemp /tmp/elm-swagger-XXXXXX.json) ; \
	trap 'rm -f "$$tmp"' EXIT INT TERM ; \
	$(CURL) -fsSL --retry 2 --retry-delay 2 -o $$tmp $(lm_swagger_url) || { \
	  echo "$(ER_STRING) could not download $(lm_swagger_url)" ; \
	  echo "  If you are online, the likely cause is the Cloudflare bot challenge" ; \
	  echo "  LogicMonitor has served this URL from before (it returns an HTML" ; \
	  echo "  interstitial, and only a real browser can answer it). Either way," ; \
	  echo "  fetch that URL in a browser, save the JSON, then run:" ; \
	  echo "    make swaggerfile FILE=~/Downloads/swagger.$(JSN)" ; \
	  exit 1 ; } ; \
	$(JQ) -e 'has("paths")' $$tmp >/dev/null 2>&1 || { \
	  echo "$(ER_STRING) $(lm_swagger_url) did not return a swagger document" ; \
	  echo "  got $$(wc -c < $$tmp | tr -d ' ') bytes starting: $$(head -c 60 $$tmp | tr -d '\n')" ; \
	  echo "  swagger.documented.$(JSN) has been left as it was." ; \
	  exit 1 ; } ; \
	$(JQ) . $$tmp > swagger.documented.$(JSN)
	@echo "$(OK_STRING) $@ ($$($(JQ) '.paths | length' swagger.documented.$(JSN)) paths, $$(wc -c < swagger.documented.$(JSN) | tr -d ' ') bytes written)"
	@echo "  review with: git diff --stat swagger.documented.$(JSN)"

.PHONY: swaggerfile
swaggerfile: | JQ-exists ## Install a browser-saved spec: make swaggerfile FILE=~/Downloads/swagger.json
	@[ -n "$(FILE)" ] || { \
	  echo "$(ER_STRING) no FILE= given" ; \
	  echo "  This target installs a spec you already have as the snapshot:" ; \
	  echo "    make swaggerfile FILE=~/Downloads/swagger.$(JSN)" ; \
	  echo "  To download and install in one step, use: make swagger" ; \
	  exit 1 ; }
	@[ -r "$(FILE)" ] || { echo "$(ER_STRING) cannot read $(FILE)" ; exit 1 ; }
	@echo "$(IN_STRING) reading $(FILE)"
	@$(JQ) -e . "$(FILE)" >/dev/null 2>&1 || { \
	  echo "$(ER_STRING) $(FILE) is not valid JSON" ; \
	  echo "  got $$(wc -c < "$(FILE)" | tr -d ' ') bytes starting: $$(head -c 60 "$(FILE)" | tr -d '\n')" ; \
	  echo "  If that looks like HTML you saved the Cloudflare interstitial, not" ; \
	  echo "  the spec -- let the browser finish the check, then save the JSON." ; \
	  exit 1 ; }
	@$(JQ) -e '(.paths | length) > 0' "$(FILE)" >/dev/null 2>&1 || { \
	  echo "$(ER_STRING) $(FILE) is JSON but has no paths -- not a swagger document" ; \
	  exit 1 ; }
	@$(JQ) -e '.info.version | startswith("3.")' "$(FILE)" >/dev/null 2>&1 || { \
	  echo "$(ER_STRING) $(FILE) is not the v3 spec (info.version = $$($(JQ) -r '.info.version // "absent"' "$(FILE)"))" ; \
	  echo "  elm is v3-only. Fetch the api-v3 spec: $(lm_swagger_url)" ; \
	  exit 1 ; }
	@$(JQ) -e '.basePath == "/santaba/rest"' "$(FILE)" >/dev/null 2>&1 || \
	  echo "  warning: basePath is $$($(JQ) -r '.basePath // "absent"' "$(FILE)"), expected /santaba/rest"
	@if [ -r swagger.documented.$(JSN) ] ; then \
	  $(JQ) -rn --slurpfile old swagger.documented.$(JSN) --slurpfile new "$(FILE)" '($$old[0].paths|keys) as $$o | ($$new[0].paths|keys) as $$n | "  paths: \($$o|length) -> \($$n|length)   added \(($$n-$$o)|length), removed \(($$o-$$n)|length)"' ; \
	  $(JQ) -e -n --slurpfile old swagger.documented.$(JSN) --slurpfile new "$(FILE)" '($$new[0].paths|length) >= (($$old[0].paths|length) * 3 / 4)' >/dev/null || { \
	    echo "$(ER_STRING) that is more than a quarter fewer paths than the current spec" ; \
	    echo "  a partial or truncated save is the usual cause. swagger.documented.$(JSN)" ; \
	    echo "  has been left as it was. Re-save and try again, or if upstream really" ; \
	    echo "  did shrink, overwrite it by hand." ; \
	    exit 1 ; } ; \
	fi
	@tmp=$$(mktemp ./swagger.documented.XXXXXX) ; \
	trap 'rm -f "$$tmp"' EXIT INT TERM ; \
	$(JQ) . "$(FILE)" > "$$tmp" && mv "$$tmp" swagger.documented.$(JSN)
	@echo "$(OK_STRING) $@ (imported $(FILE))"
	@echo "  review with: git diff --stat swagger.documented.$(JSN)"
	@echo "  then rebuild: make clean && make && make install"
	@echo "  note: committing needs LEAK_SCAN_SKIP=1 -- the spec's documented"
	@echo "  netscan example subnet trips the leak scan's private-IP check"

.PHONY: cfg
cfg: $(cfgdir)/config.example.ini ## Create config dir, copy example file and set permissions of all config files
	@echo "$(OK_STRING) $@"

.PHONY: $(cfgdir)/config.example.ini
$(cfgdir)/config.example.ini: config.example.ini | $(cfgdir)
	cmp -s $< $@ || cp $< $@
	chmod 600 $(@D)/*
	@if [ ! -s $(@D)/config.ini ] ; then \
		echo ;\
		echo "$(OK_COLOR)>>> API credentials can be placed in an ini file <<<$(NO_COLOR)" ;\
		echo ;\
		echo "cp $(@D)/config.example.ini $(@D)/config.ini" ;\
		echo "vi $(@D)/config.ini" ;\
		echo ;\
		echo ;\
	fi
	@echo "$(OK_STRING) $@"

# BUILD AND INSTALL COMMANDS
# =======================================
# do not change

.PHONY: render _render
render: init ## Make python commands from templates and install requirements
	$(MAKE) _render
	@echo "$(OK_STRING) $@"

_render: engine.$(PY) $(prog) elm-completion.bash $(name).1 $(cmddir)/__init__.$(PY)

$(cmddir)/__init__.$(PY): | $(cmddir)
	touch $@
	@echo "$(OK_STRING) $@"

elm-completion.bash: $(jnjdir)/elm-completion.bash.$(J2) $(defdir)/commands.$(JSN) | JINJA-exists
	$(JINJA) $^ $(OUTPUT_OPTION)
	@echo "$(OK_STRING) $@"

# The man page: hand-written sections in the template, the COMMANDS section
# from commands.json, the version from _version.py and the date it was last
# committed (the release date; today's outside git). mandoc warns without one.
$(name).1: $(jnjdir)/$(name).1.$(J2) $(defdir)/commands.$(JSN) _version.$(PY) | JINJA-exists
	$(JINJA) -D version=$$(sed -n "s/^__version__ = '\(.*\)'/\1/p" _version.$(PY)) \
	  -D date=$$(git log -1 --format=%cs -- _version.$(PY) 2>/dev/null | grep . || date +%F) \
	  $(jnjdir)/$(name).1.$(J2) $(defdir)/commands.$(JSN) $(OUTPUT_OPTION)
	@echo "$(OK_STRING) $@"

$(prog): $(jnjdir)/$(prog).$(J2) $(defdir)/commands.$(JSN) $(CMDTARGETS) | JINJA-exists
	$(JINJA) $(jnjdir)/$(prog).$(J2) $(defdir)/commands.$(JSN) $(OUTPUT_OPTION)
	@echo "$(OK_STRING) $@"

engine.$(PY): $(jnjdir)/engine.$(PY).$(J2) $(defdir)/commands.$(JSN) | JINJA-exists
	$(JINJA) -D apiversion=$(apiversion) $^ $(OUTPUT_OPTION)
	@echo "$(OK_STRING) $@"

$(cmddir)/%.$(PY): $(jnjdir)/command.$(PY).$(J2) $(defdir)/%.$(JSN) | $(cmddir) JINJA-exists
	$(JINJA) -D apiversion=$(apiversion) $^ $(OUTPUT_OPTION)
	@echo "$(OK_STRING) $@"

.PHONY: build _build
build: init ## (Re)build the script
	$(MAKE) _render _build
	@echo "$(OK_STRING) $@"

_build: $(pyidistdir)/$(name)/$(name)

# Real inputs are the rendered sources: engine.py, elm.py (which itself depends
# on $(CMDTARGETS), so it re-renders whenever any command module changes) and
# the _cmds package marker. reqs is order-only -- it still runs every time to
# keep deps installed, but being phony it must NOT be a normal prerequisite or
# it would force a full rebuild on every make/install/docs invocation.
$(pyidistdir)/$(name)/$(name): engine.$(PY) $(prog) $(cmddir)/__init__.$(PY) | reqs PYTHON-exists PYINST-exists
	$(PIP) $(PIPFLAGS) $(EDITABLE) .
	$(PYINST) $(PYINSTFLAGS) $(prog)
	-find $(pyidistdir)/$(name)/_internal -type d -name tests \( -path '*/pandas/*' -o -path '*/numpy/*' \) -prune -exec $(RM) -r {} +
	@echo "$(OK_STRING) $@"

.PHONY: completion
completion: $(compdir)/$(name) ## Install bash completion to XDG data dir

$(compdir)/$(name): elm-completion.bash | $(compdir)
	cp elm-completion.bash $(compdir)/$(name)
	@echo "$(OK_STRING) bash completion installed to $(compdir)/$(name)"

.PHONY: man
man: $(mandir)/$(name).1 ## Install the man page to the XDG data dir
	@man -w $(name) >/dev/null 2>&1 || { echo "$(WR_COLOR)Note:$(NO_COLOR) man does not look in $(XDG_DATA_HOME)/man yet. Add to ~/.bash_profile (the trailing colon keeps the system pages):" ; echo "export MANPATH=\"$(XDG_DATA_HOME)/man:\$$MANPATH\"" ; }

$(mandir)/$(name).1: $(name).1 | $(mandir)
	install -m 644 $< $@
	@echo "$(OK_STRING) man page installed to $@"

# Like all/build, install must run init first and then re-invoke make:
# from a clean tree CMDTARGETS is computed before init creates _defs/, so a
# plain prerequisite chain would build the binary with no command modules
# (and fail earlier at JINJA-exists, since only init installs jinja2-cli).
.PHONY: install _install
install: init ## (Re)installs the script and modifies the path
	$(MAKE) _render _build _install
	@echo
	@echo "$(OK_COLOR)>>> If needed, you can add \$${HOME}/bin to your \$$PATH like this <<<$(NO_COLOR)"
	@echo
	@echo "echo 'export PATH=\"\$${HOME}/bin:\$${PATH}\"' >> \$${HOME}/.bash_profile"
	@echo "source ~/.bash_profile"
	@echo
	@echo "$(OK_COLOR)>>> Bash completion installed to $(compdir)/$(name) <<<$(NO_COLOR)"
	@echo "bash-completion 2.x sources this automatically. If not working, add to ~/.bash_profile:"
	@echo "source $(compdir)/$(name)"
	@echo
	@echo "$(OK_COLOR)>>> Finished <<<$(NO_COLOR)"
	@echo
	@echo "You can now run '$(OK_COLOR)elm$(NO_COLOR)' from anywhere on the cli"
	@uname -s | grep -q Darwin && echo "$(WR_COLOR)Note:$(NO_COLOR) macOS Gatekeeper verifies new binaries on first run - expect 10-30 seconds once per install, then normal speed" || true
	@echo
	@echo "$(OK_STRING) $@"

_install: $(bindir)/$(name) cfg completion man

.PHONY: hooks
hooks: ## Install git hooks (run once after cloning)
	git config core.hooksPath .githooks
	@echo "$(OK_STRING) $@"

# README blocks kept in sync by `make docs`, as <marker-name>:<elm args>.
# Each maps to a <!-- NAME-start --> / <!-- NAME-end --> pair in README.md;
# an empty args field means the top-level `elm --help`. Add a pair here and in
# README.md to keep another block from going stale.
DOCS_BLOCKS := elm-help: elm-cmd-help:DeviceList

.PHONY: docs
docs: $(testbin) ## Inject elm --help output into README.md between marker comments
	@help=$$(mktemp /tmp/elm-help-XXXXXX.txt) ; \
	readme=$$(mktemp /tmp/elm-readme-XXXXXX.md) ; \
	trap 'rm -f "$$help" "$$readme"' EXIT INT TERM ; \
	for block in $(DOCS_BLOCKS) ; do \
	  name=$${block%%:*} ; args=$${block#*:} ; \
	  grep -q -- "<!-- $$name-start -->" README.md || { echo "$(ER_STRING) marker <!-- $$name-start --> not found in README.md" ; exit 1 ; } ; \
	  $(testbin) $$args --help | sed 's|$(HOME)|/home/user|g' > $$help ; \
	  grep -q '^Usage:' $$help || { echo "$(ER_STRING) $(testbin) $$args --help produced no usage output; README.md left unchanged" ; exit 1 ; } ; \
	  $(AWK) -v helpfile="$$help" -v start="<!-- $$name-start -->" -v end="<!-- $$name-end -->" '$$0 == start {print; print "```text"; while ((getline line < helpfile) > 0) print line; print "```"; skip=1; next} $$0 == end {skip=0} !skip{print}' README.md > $$readme || exit 1 ; \
	  cp $$readme README.md ; \
	done
	@echo "$(OK_STRING) $@"

$(bindir)/$(name): $(pyidistdir)/$(name)/$(name) | $(bindir)
	$(RM) -r $(dir $@)_internal
	cp -r $(pyidistdir)/$(name)/_internal $(dir $@)
	install -m 755 $< $@
	@echo "$(OK_STRING) $@"

.PHONY: reqs
reqs: $(REQUIREMENTS) upgrade | PYTHON-exists ## Install python requirements
	$(PIP) $(PIPFLAGS) -r $<
	@echo "$(OK_STRING) $@"

.PHONY: upgrade
upgrade: $(VENV) | PYTHON-exists ## Upgrade pip
	$(PIP) $(PIPFLAGS) --upgrade pip

$(VENV): | PYTHON-exists
	$(PYTHON) -m venv $@
	@echo "$(OK_STRING) $@"

# TESTS
# =======================================
# do not change

.PHONY: test
test: testbinary testdocs testman testbasic testallow testmulti testfmts testfmtcont testpage testsqlite testverb testid ## Run quick and simple tests
	@echo "$(OK_STRING) $@"

.PHONY: testlong
testlong: testbinary testhelp testcount testtotal testtext ## Tests that take a long time to complete
	@echo "$(OK_STRING) $@"

# The tests run the built binary and do not rebuild it. Say which binary, and
# stop if what it is built from changed after it was built: on 2026-10-30 two
# machines failed testoffline on a binary from before the change under test.
# elm's version stays put between releases, so the build time and git describe
# say more.
BINSOURCES := _jnja elm-notes.yaml mkinfo.$(PY) _version.$(PY) swagger.documented.json swagger.undocumented.json requirements.txt

.PHONY: testbinary
testbinary: ## Show which binary the tests run, and stop if it is older than its sources
	@test -x $(testbin) || { echo "$(ER_STRING) no $(testbin): run make (or make install) first" ; exit 1 ; }
	@echo "testing: $(testbin) is $$($(testbin) --version), built $$(date -r $(testbin) '+%Y-%m-%d %H:%M'), tree $$(git describe --tags --always --dirty 2>/dev/null || echo unknown)"
	@newer=$$(find $(BINSOURCES) -type f -newer $(testbin) 2>/dev/null | head -3 | xargs) ; \
	  test -z "$$newer" || { echo "$(ER_STRING) $(testbin) is older than its sources ($$newer): rebuild with make (or make install), then test" ; exit 1 ; }

# Every global flag in elm --help must be in the man page: the flags are
# typed by hand in _jnja/elm.py.j2 and again in _jnja/elm.1.j2, and this is
# what keeps the second copy from going stale. Then the page must render
# without warnings, with whichever of mandoc (macOS) or groff is there.
.PHONY: testman
testman: testbinary $(name).1 ## Check the man page covers every global flag and renders cleanly (offline)
	@echo testing: every flag in elm --help is in $(name).1 ; \
	  missing=$$($(testbin) --help | grep -oE -- '--[a-z][a-z_-]*' | sort -u | while read -r flag ; do \
	    sed 's/\\-/-/g' $(name).1 | grep -qF -- "$$flag" || printf '%s ' "$$flag" ; done) ; \
	  test -z "$$missing" || { echo "$(ER_STRING) not in _jnja/$(name).1.$(J2): $$missing" ; exit 1 ; }
	@echo testing: $(name).1 renders without warnings ; \
	  if command -v mandoc >/dev/null ; then out=$$(mandoc -T lint -W warning $(name).1 2>&1) ; \
	  elif command -v groff >/dev/null ; then out=$$(groff -man -ww -z $(name).1 2>&1) ; \
	  else echo "  (no mandoc or groff: skipped)" ; out= ; fi ; \
	  test -z "$$out" || { echo "$$out" ; echo "$(ER_STRING) $(name).1 has warnings" ; exit 1 ; }
	@echo "$(OK_STRING) $@"

.PHONY: testdocs
testdocs: _info ## Check AI-facing docs stay within their size budgets (offline; see mkinfo.py)
	$(INFOPY) mkinfo.$(PY) --check
	@echo "$(OK_STRING) $@"

# A throwaway HOME holding one profile, 'limited', that allows only some commands.
# Dummy credentials: every assertion below must pass without contacting LM.
ALLOWHOME = h=$$(mktemp -d) && c=$$h/.config/logicmonitor/credentials && mkdir -p $$c && chmod 700 $$c && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\nallowed_commands = ['MetricsUsage', 'Device*']\n" > $$c/limited.ini && chmod 600 $$c/limited.ini && export HOME=$$h
ALLOWDONE = rc=$$? ; rm -rf $$h ; exit $$rc

.PHONY: testallow
testallow: testbinary ## Test allowed_commands and denied_commands in a profile (offline)
	@echo testing: a command the profile does not allow exits 3 ; $(ALLOWHOME) && { $(testbin) -p limited AdminList -s1 >/dev/null 2>&1 ; test $$? -eq 3 ; } ; $(ALLOWDONE)
	@echo testing: the refusal names the profile and the command to run ; $(ALLOWHOME) && $(testbin) -p limited AdminList -s1 2>&1 | grep -q "Profile 'limited' allows only" && $(testbin) -p limited AdminList -s1 2>&1 | grep -q 'elm -p limited AdminList -s1' ; $(ALLOWDONE)
	@echo testing: --info and --help are refused for it too ; $(ALLOWHOME) && { $(testbin) -p limited AdminList --info >/dev/null 2>&1 ; test $$? -eq 3 ; } && { $(testbin) -p limited AdminList --help >/dev/null 2>&1 ; test $$? -eq 3 ; } ; $(ALLOWDONE)
	@echo testing: allowed and wildcard-matched commands still work ; $(ALLOWHOME) && $(testbin) -p limited MetricsUsage --info | grep -q '^GET ' && $(testbin) -p limited DeviceById --info | grep -q '^GET ' ; $(ALLOWDONE)
	@echo testing: elm --help lists only allowed commands ; $(ALLOWHOME) && $(testbin) -p limited --help | grep -q '^  MetricsUsage' && ! $(testbin) -p limited --help | grep -q '^  AdminList' ; $(ALLOWDONE)
	@echo testing: elm --list shows what a profile allows ; $(ALLOWHOME) && $(testbin) --list | grep -q 'limited  (allows: MetricsUsage, Device\*)' ; $(ALLOWDONE)
	@echo testing: allowed_commands = None is an error, not allow-all ; $(ALLOWHOME) && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\nallowed_commands = None\n" > $$c/nulled.ini && chmod 600 $$c/nulled.ini && { $(testbin) -p nulled DeviceList --info >/dev/null 2>&1 ; test $$? -eq 1 ; } ; $(ALLOWDONE)
	@echo testing: the refusal says how to ask for the command ; $(ALLOWHOME) && $(testbin) -p limited AdminList -s1 2>&1 | grep -q "add 'AdminList' to allowed_commands" ; $(ALLOWDONE)
	@echo testing: a profile that allows nothing says so in --help ; $(ALLOWHOME) && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\nallowed_commands = []\n" > $$c/locked.ini && chmod 600 $$c/locked.ini && $(testbin) -p locked --help | grep -q 'none allowed by this profile' ; $(ALLOWDONE)
	@echo testing: a broken profile names the file ; $(ALLOWHOME) && printf "access_id = no quotes SHOULDNOTLEAK\n" > $$c/broken.ini && chmod 600 $$c/broken.ini && { $(testbin) -p broken DeviceList -s1 2>&1 | grep -q 'cannot parse .*broken.ini: invalid syntax at line 1' ; } && ! $(testbin) -p broken DeviceList -s1 2>&1 | grep -q SHOULDNOTLEAK ; $(ALLOWDONE)
	@echo testing: denied_commands wins over an allowed wildcard ; $(ALLOWHOME) && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\nallowed_commands = ['*']\ndenied_commands = ['Admin*']\n" > $$c/denying.ini && chmod 600 $$c/denying.ini && { $(testbin) -p denying AdminList -s1 >/dev/null 2>&1 ; test $$? -eq 3 ; } && $(testbin) -p denying AdminList -s1 2>&1 | grep -q 'AdminList is in denied_commands' && $(testbin) -p denying MetricsUsage --info | grep -q '^GET ' ; $(ALLOWDONE)
	@echo testing: denied commands are left out of --help and named in it ; $(ALLOWHOME) && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\nallowed_commands = ['*']\ndenied_commands = ['Admin*']\n" > $$c/denying.ini && chmod 600 $$c/denying.ini && ! $(testbin) -p denying --help | grep -q '^  AdminList' && $(testbin) -p denying --help | grep -q "never runs: Admin\*" ; $(ALLOWDONE)
	@echo testing: denied_commands without allowed_commands ; $(ALLOWHOME) && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\ndenied_commands = ['PortalInfo']\n" > $$c/denyonly.ini && chmod 600 $$c/denyonly.ini && { $(testbin) -p denyonly PortalInfo --info >/dev/null 2>&1 ; test $$? -eq 3 ; } && $(testbin) -p denyonly AdminList --info | grep -q '^GET ' && $(testbin) --list | grep -q 'denyonly  (denies: 1 pattern)' ; $(ALLOWDONE)
	@echo testing: denied_commands = None is an error ; $(ALLOWHOME) && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\ndenied_commands = None\n" > $$c/nulldeny.ini && chmod 600 $$c/nulldeny.ini && { $(testbin) -p nulldeny DeviceList --info >/dev/null 2>&1 ; test $$? -eq 1 ; } ; $(ALLOWDONE)
	@echo testing: elm --list skips example profiles ; $(ALLOWHOME) && printf "access_id = 'x'\n" > $$c/ai.example.ini && ! $(testbin) --list | grep -q 'example' ; $(ALLOWDONE)
	@echo "$(OK_STRING) $@"

.PHONY: testmulti
testmulti: testbinary ## Test the checks on several profiles (-p a,b), on -e, and a failed request (offline)
	@echo testing: every profile must allow the command ; $(ALLOWHOME) && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\n" > $$c/open.ini && chmod 600 $$c/open.ini && { $(testbin) -p open,limited AdminList -s1 2>&1 | grep -q "Profile 'limited' allows only" ; } && { $(testbin) -p open,limited AdminList -s1 >/dev/null 2>&1 ; test $$? -eq 3 ; } ; $(ALLOWDONE)
	@echo testing: a profile listed twice is an error ; $(ALLOWHOME) && $(testbin) -p limited,limited MetricsUsage 2>&1 | grep -q 'profile listed twice' ; $(ALLOWDONE)
	@echo testing: a missing profile is named ; $(ALLOWHOME) && $(testbin) -p limited,nope MetricsUsage 2>&1 | grep -q "no profile 'nope'" ; $(ALLOWDONE)
	@echo testing: -i cannot be used with several profiles ; $(ALLOWHOME) && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\n" > $$c/open.ini && chmod 600 $$c/open.ini && $(testbin) -p open,limited -i x MetricsUsage 2>&1 | grep -q -- '-i cannot be used with several profiles' ; $(ALLOWDONE)
	@echo testing: --diff needs several profiles ; $(ALLOWHOME) && $(testbin) -p limited -d MetricsUsage 2>&1 | grep -q -- '--diff needs several profiles' ; $(ALLOWDONE)
	@echo testing: -e refuses two separate lists ; $(ALLOWHOME) && { $(testbin) -p limited -e contacts -e privileges MetricsUsage 2>&1 | grep -q 'are separate lists' ; } ; $(ALLOWDONE)
	@echo testing: --info lists the fields inside a nested field ; $(testbin) RoleList --info | grep -q 'privileges.: objectId, objectName'
	@echo testing: a request that cannot connect exits 1 with nothing on stdout ; $(ALLOWHOME) && out=$$(HTTPS_PROXY=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 NO_PROXY= no_proxy= $(testbin) -p limited MetricsUsage 2>/dev/null) ; test $$? -eq 1 && test -z "$$out" ; $(ALLOWDONE)
	@echo testing: and says why on stderr ; $(ALLOWHOME) && HTTPS_PROXY=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 NO_PROXY= no_proxy= $(testbin) -p limited MetricsUsage 2>&1 >/dev/null | grep -q 'Request failed' ; $(ALLOWDONE)
	@echo testing: --diff refuses -f curl ; $(ALLOWHOME) && printf "access_id = 'x'\naccess_key = 'x'\naccount_name = 'example'\n" > $$c/open.ini && chmod 600 $$c/open.ini && $(testbin) -p open,limited -d -f curl MetricsUsage 2>&1 | grep -q -- '--diff compares rows' ; $(ALLOWDONE)
	@echo "$(OK_STRING) $@"

.PHONY: testbasic
testbasic: testbasicoffline ## Test basic flags (the -f api/curl/wget/sqlite lines connect to LM)
	@echo testing: multiple -F flags both appear in URL ; $(testbin) -f api DeviceList -F 'hostStatus:normal' -F 'displayName~foo' -s1 2>/dev/null | grep -q 'hostStatus'
	@echo testing: trailing backslash in filter value is escaped ; $(testbin) -f api DeviceList -F 'name~foo\' -s1 2>/dev/null | grep -q 'filter=name~%22foo%5C%5C%22'
	@echo testing: embedded quote in filter value is escaped ; $(testbin) -f api DeviceList -F 'name~a"b' -s1 2>/dev/null | grep -q 'filter=name~%22a%5C%22b%22'
	@echo testing: -F now-1h is sent as epoch seconds ; t=$$(( $$(date +%s) - 3600 )) ; $(testbin) -f api AlertList -F 'startEpoch>:now-1h' -s1 2>/dev/null | grep -qE "startEpoch%3E%3A%22($$t|$$((t+1))|$$((t+2)))%22"
	@echo testing: -F now on a millisecond field is sent in ms ; $(testbin) -f api SDTList -F 'startDateTime<:now+7d' -s1 2>/dev/null | grep -qE 'startDateTime%3C%3A%22[0-9]{13}%22'
	@echo testing: -F last month two ways sends the same ; a=$$($(testbin) -f api AlertList -F 'startEpoch:now-1M/M' -s1 2>/dev/null | grep -o 'filter=[^&]*') ; b=$$($(testbin) -f api AlertList -F 'startEpoch>:now-1M/M,startEpoch<:now-1M/M' -s1 2>/dev/null | grep -o 'filter=[^&]*') ; [ -n "$$a" ] && [ "$$a" = "$$b" ]
	@echo testing: -F a month after : is sent as its start and end ; $(testbin) -f api AlertList -F 'startEpoch:2026-07' -s1 2>/dev/null | grep -qE 'startEpoch%3E%3A%22[0-9]{10}%22%2CstartEpoch%3C%22[0-9]{10}%22'
	@echo testing: -F an alert end past now is sent as now ; t=$$(date +%s) ; v=$$($(testbin) -f api AlertList -F 'endEpoch:now/d' -s1 2>/dev/null | grep -oE 'endEpoch%3C%3A%22[0-9]{10}' | grep -oE '[0-9]{10}$$') ; [ -n "$$v" ] && [ $$v -ge $$t ] && [ $$v -le $$((t+30)) ]
	@echo testing: -F a year is 1 Jan to 1 Jan ; a=$$($(testbin) -f api AlertList -F 'startEpoch:2026' -s1 2>/dev/null | grep -o 'filter=[^&]*') ; b=$$($(testbin) -f api AlertList -F 'startEpoch>:2026-01,startEpoch<2027-01' -s1 2>/dev/null | grep -o 'filter=[^&]*') ; [ -n "$$a" ] && [ "$$a" = "$$b" ]
	@echo testing: -F last year as now-1y/y is the same as the year ; y=$$(( $$(date +%Y) - 1 )) ; a=$$($(testbin) -f api AlertList -F 'startEpoch:now-1y/y' -s1 2>/dev/null | grep -o 'filter=[^&]*') ; b=$$($(testbin) -f api AlertList -F "startEpoch:$$y" -s1 2>/dev/null | grep -o 'filter=[^&]*') ; [ -n "$$a" ] && [ "$$a" = "$$b" ]
	@echo testing: -F a year-like number on a non-time field stays a number ; $(testbin) -f api AlertList -F 'severity:2026' -s1 2>/dev/null | grep -q 'severity%3A%222026%22'
	@echo testing: -t shows epochs as local times ; $(testbin) -t -f csv AlertList -F 'cleared:false' -f startEpoch -s1 2>/dev/null | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} '
	@echo testing: -r adds FIELDDays after each time, empty for 0 ; $(testbin) -r -f csv AlertList -F 'cleared:false' -f startEpoch,endEpoch -s1 2>/dev/null | tr -d '\r' | { read -r h ; read -r r ; [ "$$h" = endEpoch,endEpochDays,startEpoch,startEpochDays ] && echo "$$r" | grep -qE '^0,,[0-9]{10},[0-9]+$$' ; }
	@echo testing: -r with -t converts the time but not its days ; $(testbin) -r -t -f csv AlertList -F 'cleared:false' -f startEpoch -s1 2>/dev/null | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} [^,]*,[0-9]+$$'
	@echo testing: curl format outputs curl command ; $(testbin) -f curl DeviceList -s1 2>/dev/null | grep -q '^curl '
	@echo testing: wget format outputs wget command ; $(testbin) -f wget DeviceList -s1 2>/dev/null | grep -q '^wget '
	@echo testing: sqlite format requires -o flag ; $(testbin) -f sqlite MetricsUsage 2>&1 | grep -q 'requires -o'
	@echo "$(OK_STRING) $@"

# testbasic without the lines that send a request (-f api/curl/wget/sqlite):
# needs only a default config profile, dummy credentials will do
.PHONY: testbasicoffline
testbasicoffline: testhelp ## Test basic flags, no request sent    (offline)
	@echo testing: $(testbin) ; $(testbin) >/dev/null
	@echo testing: $(testbin) --help ; $(testbin) --help >/dev/null
	@echo testing: $(testbin) -h ; $(testbin) -h >/dev/null
	@echo testing: $(testbin) --version ; $(testbin) --version >/dev/null
	@echo testing: $(testbin) -V ; $(testbin) -V >/dev/null
	@echo testing: $(testbin) --help includes --profile ; $(testbin) --help | grep -q -- '--profile'
	@echo testing: --profile foo.ini strips .ini extension ; $(testbin) --profile __elm_test__.ini DeviceList 2>&1 | grep -qE 'Config file:.*__elm_test__\.ini$$'
	@echo testing: --config names a missing file ; $(testbin) --config __elm_missing__.ini DeviceList --help 2>&1 | grep -qE 'Error: .*--config.*__elm_missing__\.ini.*does not exist'
	@echo testing: $(testbin) --list ; $(testbin) --list >/dev/null
	@echo testing: $(testbin) -l ; $(testbin) -l >/dev/null
	@echo testing: --list marks default profile active ; $(testbin) --list | grep -q '^\* config'
	@echo testing: --help includes --list ; $(testbin) --help | grep -q -- '--list'
	@echo testing: a command with one id also takes --id ; $(testbin) DeviceDatasourceList --help | grep -q -- '--deviceId, --id' && $(testbin) DeviceDatasourceList --info | grep -q -- '--deviceId integer (required, or --id)' && ! $(testbin) DeviceDatasourceById --help | grep -q -- '--deviceId, --id' && $(testbin) DeviceDatasourceList --deviceId 1 --id 2 2>&1 | grep -q 'give it once'
	@echo testing: $(testbin) --ai ; $(testbin) --ai >/dev/null
	@echo testing: --ai output includes elm-notes.yaml ; $(testbin) --ai | grep -q 'elm-notes.yaml'
	@echo testing: --help includes --ai ; $(testbin) --help | grep -q -- '--ai'
	@echo testing: command flag before command gets a hint ; $(testbin) -c DeviceList 2>&1 | grep -q 'Hint: -c is a command option: put it after'
	@echo testing: -s before command hints at --size ; $(testbin) -s 5 DeviceList 2>&1 | grep -q 'for --size put it after'
	@echo testing: -f before command hints at --fields ; $(testbin) -f id DeviceList 2>&1 | grep -q 'for --fields put it after'
	@echo testing: global flag after command gets a hint ; $(testbin) DeviceList -H 2>&1 | grep -q 'Hint: -H is a global option: put it before'
	@echo testing: -s after a command with no --size is not sent to --proxy ; $(testbin) LogAlerts -s1 2>&1 | grep -q 'Hint: LogAlerts has no -s (--size). Before the command name, -s is --proxy'
	@echo testing: -o after command hints at --filename ; $(testbin) DeviceList -o out.csv 2>&1 | grep -q 'for --filename put it before'
	@echo testing: format name as --fields gets a hint ; $(testbin) DeviceList -f csv 2>&1 | grep -q 'for --format put it before'
	@echo testing: --info shows path, notes and fields ; $(testbin) AlertList --info | grep -q '^GET /alert/alerts' && $(testbin) AlertList --info | grep -q '^Notes' && $(testbin) AlertList --info | grep -q '^  severity: integer'
	@echo testing: --info needs no id for a command that requires one ; $(testbin) DeviceDatasourceList --info | grep -q -- '--deviceId integer (required, or --id)'
	@echo testing: --info and --help need no credentials ; h=$$(mktemp -d) && HOME=$$h $(testbin) AlertList --info | grep -q '^GET ' && HOME=$$h $(testbin) AlertList --help | grep -q 'Usage:' ; rc=$$? ; rm -rf $$h ; exit $$rc
	@echo testing: --ai points at --info ; $(testbin) --ai | grep -q 'elm COMMAND --info'
	@echo testing: -F field not in the swagger is refused, with a suggestion ; $(testbin) AlertList -F sevrity:4 2>&1 | grep -q "no field 'sevrity' in AlertList (did you mean severity?"
	@echo testing: -F refuses a mistyped operator ; $(testbin) DeviceList -F 'displayName:~x' 2>&1 | grep -q "':~' in 'displayName:~x' is not an operator"
	@echo testing: -F refuses a relative time with an unknown unit ; $(testbin) AlertList -F 'startEpoch>:now-1q' 2>&1 | grep -q 'is not a relative time'
	@echo testing: -F refuses now after : without a period ; $(testbin) AlertList -F 'startEpoch:now' 2>&1 | grep -q 'matches one second'
	@echo testing: -F refuses a time range with its bounds swapped ; $(testbin) AlertList -F 'startEpoch>:now-1d,startEpoch<:now-2d' 2>&1 | grep -q 'are the bounds the wrong way round'
	@echo testing: -F refuses an alert end after now ; $(testbin) AlertList -F 'endEpoch>:now+1h' 2>&1 | grep -q 'endEpoch after now matches no alert'
	@echo testing: -F refuses a date that does not exist ; $(testbin) AlertList -F 'startEpoch:2026-02-30' 2>&1 | grep -q "'2026-02-30' is not a date"
	@echo testing: -F keeps now as a plain value after : ; ! $(testbin) DeviceList -F 'displayName:now' 2>&1 | grep -q 'relative time'
	@echo testing: -F with a dotted field checks the part before the dot ; ! $(testbin) DeviceList -F customProperties.name:x 2>&1 | grep -q 'no field'
	@echo testing: -F takes a value in LM quotes as the value ; $(testbin) -vvv DeviceList -F 'displayName:"x y"' -s1 2>&1 | grep -q "filters_fmtchkd: \['displayName:\"x y\"'\]"
	@echo testing: -f field not in the swagger is refused, with a suggestion ; $(testbin) DeviceList -f id,uptime 2>&1 | grep -q "no field 'uptime' (did you mean upTimeInSeconds?) in DeviceList"
	@echo testing: -f takes a field LM returns that only the undocumented swagger lists ; ! $(testbin) DeviceList -f sdtStatus -s1 2>&1 | grep -q 'no field'
	@echo testing: -f takes a field only a subtype has ; ! $(testbin) WebsiteList -f host -s1 2>&1 | grep -q 'no field'
	@echo "$(OK_STRING) $@"

.PHONY: testoffline
testoffline: testbinary testdocs testman testbasicoffline testallow testmulti ## Run every test that needs no credentials
	@echo "$(OK_STRING) $@"

.PHONY: testtext
testtext: testH testI testHI testhead testfoot testheadfoot ## Test commands that alter columns, indices, header and footer
	@echo "$(OK_STRING) $@"

.PHONY: testhelp
testhelp: testbinary ## Test all commands with help flag
	@$(foreach cmd,$(TSTTARGETS), \
		echo testing: $(testbin) $(cmd) --help ;\
		$(testbin) $(cmd) --help >/dev/null || exit 1 ;\
		)
	@echo "$(OK_STRING) $@"

.PHONY: testid
testid: ## Test a command with an id flag                (connects to LM)
	@echo testing: $(testbin) AdminById --id 2 ; $(testbin) AdminById --id 2 ;
	@echo "$(OK_STRING) $@"

.PHONY: testcount
testcount: ## Test 'non-required' commands with count flag  (connects to LM)
	@$(foreach cmd,$(NONREQTARGETS), \
		echo testing: $(testbin) $(cmd) -c ;\
		$(testbin) $(cmd) -c || exit 1 ;\
		)
	@echo "$(OK_STRING) $@"

.PHONY: testcountdbg
testcountdbg: ## Test count flag with verbose debug output (connects to LM)
	@$(foreach cmd,$(NONREQTARGETS), \
		echo testing: $(testbin) -vv $(cmd) -c ;\
		$(testbin) -vv $(cmd) -c || exit 1 ;\
		)

.PHONY: testtotal
testtotal: ## Test 'non-required' commands with total flag  (connects to LM)
	@$(foreach cmd,$(NONREQTARGETS), \
		echo testing: $(testbin) $(cmd) -C ;\
		$(testbin) $(cmd) -C || exit 1 ;\
		)
	@echo "$(OK_STRING) $@"

.PHONY: testfmts
testfmts: ## Test a command with all formats               (connects to LM)
	@$(foreach fmt,$(FORMATS_ALL), \
		echo testing: $(testbin) --format $(fmt) MetricsUsage ; \
		$(testbin) --format $(fmt) MetricsUsage || exit 1 ; \
	)
	@echo "$(OK_STRING) $@"

# testfmts only checks exit 0; this asserts each format's output is actually
# that format (catches a format silently producing the wrong structure or
# being aliased to another). Anchored to MetricsUsage like the other targets.
.PHONY: testfmtcont
testfmtcont: | JQ-exists ## Assert each format's output really is that format (connects to LM)
	@echo testing: csv is comma-delimited ; $(testbin) -f csv MetricsUsage 2>/dev/null | head -1 | grep -qE '^[A-Za-z].*,'
	@echo testing: tsv contains a real tab ; $(testbin) -f tsv MetricsUsage 2>/dev/null | grep -q "$$(printf '\t')"
	@echo testing: html is a minified table ; $(testbin) -f html MetricsUsage 2>/dev/null | grep -q '<table border=1'
	@echo testing: prettyhtml is a non-minified table ; $(testbin) -f prettyhtml MetricsUsage 2>/dev/null | grep -q 'border="1"'
	@echo testing: jira uses '||' header delimiter ; $(testbin) -f jira MetricsUsage 2>/dev/null | grep -q '||'
	@echo testing: json is valid and wrapped in command name ; $(testbin) -f json MetricsUsage 2>/dev/null | $(JQ) -e 'has("MetricsUsage")' >/dev/null
	@echo testing: jsonl is valid json per line and unwrapped ; out=$$($(testbin) -f jsonl MetricsUsage 2>/dev/null) ; echo "$$out" | $(JQ) -se 'length>0 and all(.[]; type=="object")' >/dev/null && ! echo "$$out" | grep -q MetricsUsage
	@echo testing: prettyjson is multi-line and wrapped ; out=$$($(testbin) -f prettyjson MetricsUsage 2>/dev/null) ; echo "$$out" | grep -q MetricsUsage && [ "$$(echo "$$out" | wc -l)" -gt 1 ]
	@echo testing: xml is compact ; $(testbin) -f xml MetricsUsage 2>/dev/null | grep -q '<data><row>'
	@echo testing: prettyxml is indented ; $(testbin) -f prettyxml MetricsUsage 2>/dev/null | grep -q '^  <row>'
	@echo testing: gfm has a markdown separator row ; $(testbin) -f gfm MetricsUsage 2>/dev/null | grep -q '^|-'
	@echo testing: latex has a tabular environment ; $(testbin) -f latex MetricsUsage 2>/dev/null | grep -q 'begin{tabular}'
	@echo testing: md is a markdown table, not the old simple style ; $(testbin) -f md MetricsUsage 2>/dev/null | grep -q '^|-'
	@echo testing: pipe has alignment colons ; $(testbin) -f pipe MetricsUsage 2>/dev/null | grep -q -- '-:'
	@echo testing: rst is a grid table ; $(testbin) -f rst MetricsUsage 2>/dev/null | grep -q '==='
	@echo testing: tab has a separator line ; $(testbin) -f tab MetricsUsage 2>/dev/null | grep -q -- '-----'
	@echo testing: raw is a python dict repr ; $(testbin) -f raw MetricsUsage 2>/dev/null | grep -q "{'"
	@echo testing: txt has no separator line ; $(testbin) -f txt MetricsUsage 2>/dev/null | sed -n 2p | grep -qE '^ *[0-9]'
	@echo testing: api prints the authorization header ; $(testbin) -f api MetricsUsage 2>/dev/null | grep -q '^Authorization: LMv1'
	@echo testing: curl prints a curl command ; $(testbin) -f curl MetricsUsage 2>/dev/null | grep -q '^curl -H'
	@echo testing: wget prints a wget command ; $(testbin) -f wget MetricsUsage 2>/dev/null | grep -q '^wget '
	@echo testing: values single-field is a bare value with no header ; $(testbin) -f values MetricsUsage -f numberOfDevices 2>/dev/null | grep -qE '^[0-9]+$$'
	@echo testing: values multi-field is tab-separated with no header ; out=$$($(testbin) -f values MetricsUsage -f numberOfDevices,numberOfStandardDevices 2>/dev/null) ; echo "$$out" | grep -q "$$(printf '\t')" && ! echo "$$out" | grep -qi 'numberOfDevices'
	@echo "$(OK_STRING) $@"

# Pagination regressions: jsonl used to emit a trailing blank line (to_json
# already newline-terminates the last record and click.echo added another),
# so every page counted one row over; and the truncation warning compared
# total against size while ignoring offset, so it fired on the last page too.
# Note the line-count check must not go through $$(...) - that strips the
# trailing newlines the bug produced.
.PHONY: testpage
testpage: ## Assert jsonl line count and the offset-aware truncation warning (connects to LM)
	@echo testing: jsonl emits exactly one line per record ; \
		n=$$($(testbin) -f jsonl DeviceList -s 3 -f id 2>/dev/null | wc -l) ; \
		[ "$$n" -eq 3 ] || { echo "expected 3 lines, got $$n" ; exit 1 ; }
	@echo testing: truncation warning fires when more records remain ; \
		$(testbin) -f jsonl DeviceList -s 1 -f id 2>&1 >/dev/null | grep -q 'truncated by size limit'
	@echo testing: no truncation warning on the last page ; \
		total=$$($(testbin) DeviceList -C 2>/dev/null) ; \
		$(testbin) -f jsonl DeviceList -s 1 -o $$((total - 1)) -f id 2>&1 >/dev/null \
		| grep -q 'truncated by size limit' && { echo "spurious truncation warning at offset $$((total - 1))" ; exit 1 ; } || true
	@echo "$(OK_STRING) $@"

.PHONY: testsqlite
testsqlite: ## Test sqlite format with a temp file         (connects to LM)
	@tmp=$$(mktemp /tmp/elm-test-XXXXXX.sqlite) ; \
	echo "testing: sqlite format appends rows with fetched_at" ; \
	$(testbin) -f sqlite -o $$tmp MetricsUsage 2>&1 | grep -q 'Appended' || (rm -f $$tmp; exit 1) ; \
	python3 -c "import sqlite3; c=sqlite3.connect('$$tmp'); r=c.execute('SELECT fetched_at FROM metrics_usage LIMIT 1').fetchone(); assert r and r[0].endswith('Z'), 'fetched_at missing or wrong format'; print('fetched_at ok')" || (rm -f $$tmp; exit 1) ; \
	echo "testing: sqlite format appends on second run" ; \
	$(testbin) -f sqlite -o $$tmp MetricsUsage 2>/dev/null ; \
	python3 -c "import sqlite3; c=sqlite3.connect('$$tmp'); n=c.execute('SELECT COUNT(*) FROM metrics_usage').fetchone()[0]; assert n>1, f'expected >1 rows after two appends, got {n}'; print(f'append ok: {n} rows')" || (rm -f $$tmp; exit 1) ; \
	rm -f $$tmp ; \
	echo "testing: sqlite format names a changed schema (table lacks a field)" ; \
	tmp=$$(mktemp /tmp/elm-test-XXXXXX.sqlite) ; \
	python3 -c "import sqlite3; c=sqlite3.connect('$$tmp'); c.execute('CREATE TABLE metrics_usage (fetched_at TEXT)'); c.commit()" ; \
	$(testbin) -f sqlite -o $$tmp MetricsUsage 2>&1 | grep -q 'different schema' || (rm -f $$tmp; exit 1) ; \
	rm -f $$tmp
	@echo "$(OK_STRING) $@"

.PHONY: testH
testH: ## Test a command and hide headers               (connects to LM)
	@$(foreach fmt,$(FORMATS_HDR), \
		echo testing: $(testbin) -H --format $(fmt) MetricsUsage ; \
		$(testbin) -H --format $(fmt) MetricsUsage || exit 1 ; \
	)
	@echo "$(OK_STRING) $@"

.PHONY: testI
testI: ## Test a command and show index                 (connects to LM)
	@$(foreach fmt,$(FORMATS_HDR), \
		echo testing: $(testbin) -I --format $(fmt) MetricsUsage ; \
		$(testbin) -I --format $(fmt) MetricsUsage || exit 1 ; \
	)
	@echo "$(OK_STRING) $@"

.PHONY: testHI
testHI: ## Test a command, hide headers and show index   (connects to LM)
	@$(foreach fmt,$(FORMATS_HDR), \
		echo testing: $(testbin) -H -I --format $(fmt) MetricsUsage ; \
		$(testbin) -H -I --format $(fmt) MetricsUsage || exit 1 ; \
	)
	@echo "$(OK_STRING) $@"

.PHONY: testhead
testhead: ## Test a command, custom header text            (connects to LM)
	@$(foreach fmt,$(FORMATS_TXT), \
		echo testing: $(testbin) --head \"this is header text\" --format $(fmt) MetricsUsage ; \
		$(testbin) --head "this is header text" --format $(fmt) MetricsUsage || exit 1 ; \
	)
	@echo "$(OK_STRING) $@"

.PHONY: testfoot
testfoot: ## Test a command, custom footer text            (connects to LM)
	@$(foreach fmt,$(FORMATS_TXT), \
		echo testing: $(testbin) --foot \"this is footer text\" --format $(fmt) MetricsUsage ; \
		$(testbin) --foot "this is footer text" --format $(fmt) MetricsUsage || exit 1 ; \
	)
	@echo "$(OK_STRING) $@"

.PHONY: testheadfoot
testheadfoot: ## Test a command, custom header and footer text (connects to LM)
	@$(foreach fmt,$(FORMATS_TXT), \
		echo testing: $(testbin) --head \"this is header text\" --foot \"this is footer text\" --format $(fmt) MetricsUsage ; \
		$(testbin) --head "this is header text" --foot "this is footer text" --format $(fmt) MetricsUsage || exit 1 ; \
	)
	@echo "$(OK_STRING) $@"

.PHONY: testverb
testverb: ## Test the verbose flags                        (connects to LM)
	@echo testing: $(testbin) -v  MetricsUsage ; $(testbin) -v  MetricsUsage
	@echo testing: $(testbin) -vv MetricsUsage ; $(testbin) -vv MetricsUsage
	@echo "$(OK_STRING) $@"

.PHONY: fail
fail: ## A failing test
	@echo test false ; false >/dev/null

# CLEANUP
# =======================================
# do not change

.PHONY: clean
clean: nomac ## Remove generated files
	$(RM) -r $(VENV)
	$(RM) -r __pycache__
	$(RM) -r $(name).egg-info
	$(RM) -r $(cmddir) $(defdir)
	$(RM) -r $(pyiworkdir) $(pyidistdir)
	$(RM) $(prog)
	$(RM) engine.$(PY)
	$(RM) $(name).1
	$(RM) $(name).spec
	@echo "$(OK_STRING) $@"

.PHONY: nomac
nomac: ## Remove unneeded mac files
	$(RM) .DS_Store
	@echo "$(OK_STRING) $@"

# ABOUT COPY HELP
# =======================================
# do not change

.PHONY: about
about: ## About this Makefile
	@echo
	@echo 'This Makefile is used to generate files for $(name)'
	@echo
	@echo 'Run "make help" for how to run'
	@echo
	@echo 'See https://github.com/rdmarsh/$(name)'
	@echo

.PHONY: copying
copying: ## Copyright notice
	@echo
	@echo 'Copyright (C) 2021--2026 David Marsh'
	@echo 'rdmarsh@gmail.com'
	@echo
	@echo 'This program is free software: you can redistribute it and/or modify'
	@echo 'it under the terms of the GNU General Public License as published by'
	@echo 'the Free Software Foundation, either version 3 of the License, or'
	@echo '(at your option) any later version.'
	@echo
	@echo 'This program comes with ABSOLUTELY NO WARRANTY.'
	@echo 'This is free software, and you are welcome to redistribute it'
	@echo 'under certain conditions. View the file "LICENSE" for details.'
	@echo

.PHONY: help
help: ## Show this help
	@$(AWK) 'BEGIN {FS = ":.*##"; printf "\nUsage: make [flags] [option]\n"} /^[$$()% \.0-9a-zA-Z_-]+:.*?##/ { printf "  \033[36mmake %-14s\033[0m %s\n", $$1, $$2 } /^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) } ' $(MAKEFILE_LIST)
	@echo
	@echo 'Useful make flags:'
	@echo '  make -n   : dry run'
	@echo '  make -j   : run simultaneous jobs'
	@echo '  make -B   : force make target'
	@echo
	@echo 'You can override Makefile vars like so:'
	@echo '  make PYTHON=python3.12'
	@echo
