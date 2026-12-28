# Names from earlier releases. A build script that still uses one of them
# keeps working, and make warns with the name to use instead. Where both
# names are set, the _51DEGREES_ name is used. The arguments are the old
# name, the new name and any text that goes before the old name's value.
define old-name
ifdef $(1)
ifndef $(2)
$$(warning $(1) is deprecated and will be removed in a future release. Use $(2) instead.)
$(2) := $(3)$$($(1))
else
$$(warning $(1) is ignored, because $(2) is also set. Use $(2) only.)
endif
endif
endef

$(eval $(call old-name,FIFTYONEDEGREES_NGINX_VERSION,_51DEGREES_NGINX_VERSION))
$(eval $(call old-name,DONT_CLEAN_TESTS,_51DEGREES_DONT_CLEAN_TESTS))
$(eval $(call old-name,FIFTYONEDEGREES_TEST_OUTPUT,_51DEGREES_TEST_OUTPUT))
$(eval $(call old-name,STATIC_BUILD,_51DEGREES_STATIC_BUILD))
$(eval $(call old-name,51DEGREES_DD_PATH,_51DEGREES_DD_PATH))
$(eval $(call old-name,51DEGREES_IPI_PATH,_51DEGREES_IPI_PATH))
# These two named a file in the data folders.
$(eval $(call old-name,FIFTYONEDEGREES_DATAFILE,_51DEGREES_DD_PATH,$(CURDIR)/cxx/data/device-detection/))
$(eval $(call old-name,FIFTYONEDEGREES_DATAFILE_IPI,_51DEGREES_IPI_PATH,$(CURDIR)/cxx/data/ip-intelligence/))

# API chose the module on the make command line for every target, and from
# the environment too for test, as _51DEGREES_API does. override keeps the
# value from the default set below.
ifneq (,$(or $(filter command line,$(origin API)),$(filter test,$(firstword $(MAKECMDGOALS)))))
$(eval $(call old-name,API,_51DEGREES_API))
ifeq (file,$(origin _51DEGREES_API))
override _51DEGREES_API := $(_51DEGREES_API)
endif
endif

# The NGINX version to build, the first in ci/options.json, unless
# _51DEGREES_NGINX_VERSION names another in the environment or on the make
# command line.
ifndef _51DEGREES_NGINX_VERSION
	_51DEGREES_NGINX_VERSION := 1.29.3
endif

ifndef _51DEGREES_DONT_CLEAN_TESTS
	CLEANTESTS := 1
else
	CLEANTESTS := 0
endif

TESTS := tests/51degrees.t tests/51degrees_own_match.t tests/51degrees_script_upstream.t \
	tests/51degrees_web_bot_auth.t tests/51degrees_web_bot_auth_http2.t \
	tests/51degrees_web_bot_auth_http3.t tests/51degrees_web_bot_auth_tls.t \
	tests/51degrees_web_bot_auth_settings.t tests/51degrees_web_bot_auth_request.t \
	tests/51degrees_web_bot_auth_cache.t tests/51degrees_web_bot_auth_memory.t \
	tests/51degrees_sent_headers.t

# A test run writes a JUnit report to the file _51DEGREES_TEST_OUTPUT names.
# Without it, the results go to the terminal. FIFTYONEDEGREES_TEST_OUTPUT,
# from earlier releases, wrote prove's own output to its file, so a value
# mapped from it asks for no report format.
ifneq (,$(filter command line environment environment override,$(origin _51DEGREES_TEST_OUTPUT)))
	FORMATTER := --formatter TAP::Formatter::JUnit
endif

# FIFTYONEDEGREES_FORMATTER, from earlier releases, gave prove its formatter.
# It is still used unless _51DEGREES_TEST_OUTPUT itself is set, which asks
# for the JUnit report.
ifdef FIFTYONEDEGREES_FORMATTER
ifeq (,$(filter command line environment environment override,$(origin _51DEGREES_TEST_OUTPUT)))
$(warning FIFTYONEDEGREES_FORMATTER is deprecated and will be removed in a future release. Set _51DEGREES_TEST_OUTPUT to the report file instead, which writes a JUnit report.)
	FORMATTER := $(FIFTYONEDEGREES_FORMATTER)
else
$(warning FIFTYONEDEGREES_FORMATTER is ignored, because _51DEGREES_TEST_OUTPUT is also set. Use _51DEGREES_TEST_OUTPUT only.)
endif
endif


$(eval $(_51DEGREES_API):;@:)

ifneq (test,$(firstword $(MAKECMDGOALS)))
	_51DEGREES_API := hash
	# NGINX's configure adds -Wall, -Wextra and -Werror for gcc and clang. No
	# warning is switched off here. -Wno-error keeps each one a warning, so a
	# newer compiler cannot stop the build for one in NGINX's own sources. A
	# warning in the modules or the cxx sources they copy stops the build only
	# when _51DEGREES_WARNINGS_AS_ERRORS is "true", as it is in 51Degrees' own
	# builds. The configure rule below gives -Werror to those sources alone.
	ARGS := -std=gnu11 -Wall -Wno-error
ifeq (true,$(shell echo '$(_51DEGREES_WARNINGS_AS_ERRORS)' | tr A-Z a-z))
	MODULE_CC_FLAGS := -Werror
endif
endif


FULLPATH := $(shell pwd)
DATAFILE := 51Degrees-LiteV4.1.hash
DATAFILE_IPI := 51Degrees-LiteV41.ipi

MODULEPATH := $(FULLPATH)/build/modules/ngx_http_51D_module.so
FILEPATH := $(FULLPATH)/cxx/data/device-detection/$(DATAFILE)
FILEPATH_IPI := $(FULLPATH)/cxx/data/ip-intelligence/$(DATAFILE_IPI)

# A path to the device detection data file comes from _51DEGREES_DD_PATH,
# set in the environment or on the make command line. When it is not set, the
# free file in the data folder is used.
ifdef _51DEGREES_DD_PATH
	FILEPATH := $(_51DEGREES_DD_PATH)
	DATAFILE := $(notdir $(_51DEGREES_DD_PATH))
endif

# A path to the IP intelligence data file comes from _51DEGREES_IPI_PATH in
# the same way.
ifdef _51DEGREES_IPI_PATH
	FILEPATH_IPI := $(_51DEGREES_IPI_PATH)
	DATAFILE_IPI := $(notdir $(_51DEGREES_IPI_PATH))
endif

# A fresh clone has no data files. When the file in use is the free one the
# examples name by default and it is missing, the data repository's script
# downloads it. A file named any other way is never downloaded, and make stops
# with the name that gave it when it is missing.
DEFAULT_FILEPATH := $(FULLPATH)/cxx/data/device-detection/51Degrees-LiteV4.1.hash
DEFAULT_FILEPATH_IPI := $(FULLPATH)/cxx/data/ip-intelligence/51Degrees-LiteV41.ipi
GET_DATA_FILES := sh $(FULLPATH)/cxx/data/get-data-files.sh -s examples-51degrees-nginx
ifeq ($(_51DEGREES_API),ipi)
	INSTALL_DATA := data-file-ipi
else ifeq ($(_51DEGREES_API),mixed)
	INSTALL_DATA := data-file-dd data-file-ipi
else
	INSTALL_DATA := data-file-dd
endif

# The example make install writes as build/nginx.conf, from
# examples/$(_51DEGREES_API), with the file it serves in build/html. With
# _51DEGREES_API=hash it can also be config, matchMetrics, matchQuery or
# responseHeaders/responseHeader.
_51DEGREES_EXAMPLE := gettingStarted


# For dynamic builds, both the device detection and IP intelligence modules
# are built. For static builds, only the module selected by _51DEGREES_API
# (hash by default) is linked in. The two modules cannot be linked statically
# into one binary as each carries its own copy of the common sources
# compiled with different data file layout options.
ifndef _51DEGREES_STATIC_BUILD
	MODULE_ARGS := --add-dynamic-module=$(CURDIR)/51Degrees_hash_module --add-dynamic-module=$(CURDIR)/51Degrees_ipi_module
	# A dynamic build loads the module at runtime with load_module.
	LOAD_MODULE := load_module $(MODULEPATH);
	# A dynamic build loads both modules, so all of the examples run.
	EXAMPLE_TESTS := tests/examples
else
	ifeq ($(_51DEGREES_API),ipi)
		MODULE_ARGS := --add-module=$(CURDIR)/51Degrees_ipi_module
		# Only the IP intelligence example uses just the IP intelligence module.
		EXAMPLE_TESTS := tests/examples/ipiGettingStarted.t \
			tests/examples/ipiBadDataFile.t \
			tests/examples/ipiPerformanceProfile.t \
			tests/examples/signalBadDataFile.t
	else
		MODULE_ARGS := --add-module=$(CURDIR)/51Degrees_hash_module
		# The device detection examples use only the device detection module.
		# The mixed example needs both modules and so cannot run statically.
		EXAMPLE_TESTS := tests/examples/config.t tests/examples/gettingStarted.t \
			tests/examples/matchMetrics.t tests/examples/matchQuery.t \
			tests/examples/responseHeader.t tests/examples/javascript.t \
			tests/examples/signalBadDataFile.t \
			tests/examples/reloadNoDataFile.t
	endif
	# A static build links the module into the Nginx binary, so there is
	# no module to load and a load_module directive would fail to open the
	# non existent shared object.
	LOAD_MODULE :=
	# Only the examples for the single linked module are run. Each example
	# test leaves load_module out when the NGINX binary has the module
	# linked in.
endif

.PHONY hash:

clean:
	if [ -d "51Degrees_hash_module/src" ]; then \
		rm -rf 51Degrees_hash_module/src; \
	fi
	if [ -d "51Degrees_ipi_module/src" ]; then \
		rm -rf 51Degrees_ipi_module/src; \
	fi
	if [ -d "build" ]; then \
		rm -rf build; \
	fi
	if [ -f "nginx" ]; then \
		rm -f nginx; \
	fi
	if [ -f "vendor/nginx-$(_51DEGREES_NGINX_VERSION)/Makefile" ]; then \
		cd $(CURDIR)/vendor/nginx-$(_51DEGREES_NGINX_VERSION) && $(MAKE) clean; \
	fi
	if [ "$(CLEANTESTS)" -eq "1" ]; then \
		if [ -d "tests/nginx-tests" ]; then \
			rm -r tests/nginx-tests; \
		fi; \
	fi;

build: clean
	mkdir -p 51Degrees_hash_module/src/hash
	mkdir -p 51Degrees_hash_module/src/common-cxx
	# exit
	cp module_conf/hash_config 51Degrees_hash_module/config
	cp cxx/src/dd/*.c 51Degrees_hash_module/src/
	cp cxx/src/dd/*.h 51Degrees_hash_module/src/
	cp cxx/src/dd/hash/*.c 51Degrees_hash_module/src/hash/
	cp cxx/src/dd/hash/*.h 51Degrees_hash_module/src/hash/
	cp cxx/src/common/*.c 51Degrees_hash_module/src/common-cxx/
	cp cxx/src/common/*.h 51Degrees_hash_module/src/common-cxx/
	# The device detection sources include the common sources by relative
	# path, so rewrite those include paths in the copied sources to match
	# the directories they are copied to.
	find 51Degrees_hash_module/src -maxdepth 1 \( -name "*.c" -o -name "*.h" \) -exec sed -i \
		-e 's#"\.\./common/#"common-cxx/#g' {} +
	find 51Degrees_hash_module/src/hash \( -name "*.c" -o -name "*.h" \) -exec sed -i \
		-e 's#"\.\./\.\./common/#"../common-cxx/#g' {} +
	# The IP intelligence module carries its own copy of the common
	# sources as the IP intelligence data file format requires them to be
	# compiled with different data file layout options to device detection.
	# The directories are renamed (and the include paths rewritten below)
	# because nginx names addon object files by the last directory component
	# only, so directory names must be unique across the two modules.
	mkdir -p 51Degrees_ipi_module/src/ipi-common-cxx
	mkdir -p 51Degrees_ipi_module/src/ipi-graph
	cp module_conf/ipi_config 51Degrees_ipi_module/config
	cp cxx/src/ipi/*.c 51Degrees_ipi_module/src/
	cp cxx/src/ipi/*.h 51Degrees_ipi_module/src/
	cp cxx/src/ipi/graph/*.c 51Degrees_ipi_module/src/ipi-graph/
	cp cxx/src/ipi/graph/*.h 51Degrees_ipi_module/src/ipi-graph/
	cp cxx/src/common/*.c 51Degrees_ipi_module/src/ipi-common-cxx/
	cp cxx/src/common/*.h 51Degrees_ipi_module/src/ipi-common-cxx/
	# Rewrite the include paths in the copied sources to match the renamed
	# directories.
	find 51Degrees_ipi_module/src -maxdepth 1 \( -name "*.c" -o -name "*.h" \) -exec sed -i \
		-e 's#"\.\./common/#"ipi-common-cxx/#g' \
		-e 's#"graph/#"ipi-graph/#g' {} +
	find 51Degrees_ipi_module/src/ipi-graph \( -name "*.c" -o -name "*.h" \) -exec sed -i \
		-e 's#"\.\./\.\./common/#"../ipi-common-cxx/#g' {} +
	# Inject the data file layout defines into the copied IP intelligence
	# sources. Nginx does not support per module compiler flags so the
	# defines cannot be set globally without affecting the device detection
	# module. These must match the defines in ngx_http_51D_ipi_module.c.
	find 51Degrees_ipi_module/src -name "*.c" -exec sed -i \
		-e '1i #define FIFTYONE_DEGREES_LARGE_DATA_FILE_SUPPORT' \
		-e '1i #define FIFTYONE_DEGREES_REDUCED_FILE' \
		-e '1i #define _FILE_OFFSET_BITS 64' {} +


get-source:
	if [ ! -d "vendor" ]; then mkdir vendor; fi
	cd vendor && curl -L -O "http://nginx.org/download/nginx-$(_51DEGREES_NGINX_VERSION).tar.gz"
	cd vendor && tar xzf "nginx-$(_51DEGREES_NGINX_VERSION).tar.gz"

configure: build
	if [ ! -d "vendor/nginx-$(_51DEGREES_NGINX_VERSION)" ]; then $(MAKE) get-source; fi
	cd $(CURDIR)/vendor/nginx-$(_51DEGREES_NGINX_VERSION) && \
	./configure \
	--prefix=$(CURDIR)/build \
	--with-ld-opt="-lm -latomic $(MEM_LD_FLAGS)" \
	$(MODULE_ARGS) \
	--with-compat \
	--with-cc-opt="$(ARGS) $(MEM_CC_FLAGS)" \
	--with-debug \
	--sbin-path=$(CURDIR) \
	--conf-path="nginx.conf" \
	--with-http_sub_module \
	--with-http_v2_module \
	$(_51DEGREES_NGINX_ARGS)
	# NGINX's configure has no setting for one module's compiler options, so
	# -Werror and those of the sanitizer build are added to the rules it wrote
	# for the modules' sources, which build objects under objs/addon. The build
	# stops if there are none.
	if [ -n "$(strip $(MODULE_CC_FLAGS) $(MEM_MODULE_CC_FLAGS))" ]; then \
		cd $(CURDIR)/vendor/nginx-$(_51DEGREES_NGINX_VERSION) && \
		sed -i '/^objs\/addon\//,/^$$/ s/\$$(CFLAGS)/$$(CFLAGS) $(strip $(MODULE_CC_FLAGS) $(MEM_MODULE_CC_FLAGS))/' objs/Makefile && \
		grep -q -F -e '$$(CFLAGS) $(strip $(MODULE_CC_FLAGS) $(MEM_MODULE_CC_FLAGS))' objs/Makefile || \
		{ echo "objs/Makefile has no rule for the modules' sources."; exit 1; }; \
	fi

configure-no-module: clean
	if [ ! -d "vendor/nginx-$(_51DEGREES_NGINX_VERSION)" ]; then $(MAKE) get-source; fi
	cd $(CURDIR)/vendor/nginx-$(_51DEGREES_NGINX_VERSION) && \
	./configure \
	--prefix=$(CURDIR)/build \
	--with-compat \
	--with-cc-opt="-Wno-error" \
	--with-debug \
	--sbin-path=$(CURDIR) \
	--conf-path="nginx.conf" \
	--with-http_sub_module \
	--with-http_v2_module

.PHONY: data-file-dd data-file-ipi

data-file-dd:
ifeq ($(FILEPATH),$(DEFAULT_FILEPATH))
	@[ -f "$(FILEPATH)" ] || $(GET_DATA_FILES) $(notdir $(FILEPATH))
else
	@[ -f "$(FILEPATH)" ] || { echo "_51DEGREES_DD_PATH is set to $(FILEPATH), which does not exist."; exit 1; }
endif

data-file-ipi:
ifeq ($(FILEPATH_IPI),$(DEFAULT_FILEPATH_IPI))
	@[ -f "$(FILEPATH_IPI)" ] || $(GET_DATA_FILES) $(notdir $(FILEPATH_IPI))
else
	@[ -f "$(FILEPATH_IPI)" ] || { echo "_51DEGREES_IPI_PATH is set to $(FILEPATH_IPI), which does not exist."; exit 1; }
endif

install: $(INSTALL_DATA) configure
	@[ -f "examples/$(_51DEGREES_API)/$(_51DEGREES_EXAMPLE).conf" ] || { echo "There is no example examples/$(_51DEGREES_API)/$(_51DEGREES_EXAMPLE).conf"; exit 1; }
	cd $(CURDIR)/vendor/nginx-$(_51DEGREES_NGINX_VERSION) && $(MAKE) install
	sed "/\/\*\*/,/\*\//d" examples/$(_51DEGREES_API)/$(_51DEGREES_EXAMPLE).conf > build/nginx.conf
	sed -i "s!%%DAEMON_MODE%%!on!g" build/nginx.conf
	sed -i "s!%%MODULE_PATH%%!!g" build/nginx.conf
	sed -i "s!%%FILE_PATH%%!$(FILEPATH)!g" build/nginx.conf
	sed -i "s!%%FILE_PATH_IPI%%!$(FILEPATH_IPI)!g" build/nginx.conf
	sed -i "s!%%TEST_GLOBALS%%!!g" build/nginx.conf
	sed -i "s!%%TEST_GLOBALS_HTTP%%!!g" build/nginx.conf
ifdef _51DEGREES_STATIC_BUILD
	# The module is linked into the Nginx binary, so remove the
	# load_module directive which would otherwise fail to open a shared
	# object that a static build does not produce.
	sed -i "/load_module/d" build/nginx.conf
endif
	case "$(_51DEGREES_EXAMPLE)" in \
		config) echo > build/html/config ;; \
		matchMetrics) echo > build/html/metrics ;; \
		matchQuery) echo > build/html/query ;; \
		responseHeaders/responseHeader) cp examples/hash/responseHeaders/response.html build/html/ ;; \
		jsExample/javascript) echo > build/html/overrides; mkdir -p build/html/jsExample; cp examples/hash/jsExample/index.html build/html/jsExample/ ;; \
		*) echo > build/html/$(_51DEGREES_API) ;; \
	esac

install-no-module: configure-no-module	
	cd $(CURDIR)/vendor/nginx-$(_51DEGREES_NGINX_VERSION) && $(MAKE) install

module: configure
	cd $(CURDIR)/vendor/nginx-$(_51DEGREES_NGINX_VERSION) && $(MAKE) modules
	if [ ! -d "build/modules" ]; then mkdir -p build/modules; fi
	cp $(CURDIR)/vendor/nginx-$(_51DEGREES_NGINX_VERSION)/objs/*.so build/modules

all-versions:
	mkdir modules
	$(foreach version, \
		1.19.0 1.19.5 1.19.8 1.20.0, \
		$(MAKE) module _51DEGREES_NGINX_VERSION=$(version); \
		mv build/modules/ngx_http_51D_module.so modules/ngx_http_51D_hash_module-$(version).so; \
		mv build/modules/ngx_http_51D_ipi_module.so modules/ngx_http_51D_ipi_module-$(version).so;)

# The sanitizer build. NGINX and the modules are built with the address
# sanitizer. The modules' own sources, and the cxx sources they copy, are
# also built with the undefined behaviour sanitizer, which stops at the
# first undefined behaviour so the test that met it fails. NGINX's own
# sources are left out of that check, as their undefined behaviour is
# NGINX's to fix and would stop every test.
set-mem:
	$(eval MEM_CC_FLAGS := -O0 -g -fsanitize=address)
	$(eval MEM_LD_FLAGS := -g -fsanitize=address,undefined)
	$(eval MEM_MODULE_CC_FLAGS := -fsanitize=undefined -fno-sanitize-recover=undefined)

mem-check: set-mem install
	
test-prep:
	if [ ! -f "tests/nginx-tests/lib/Test/Nginx.pm" ]; then \
		rm -rf tests/nginx-tests; mkdir -p tests/nginx-tests; \
		curl -fL "https://github.com/nginx/nginx-tests/archive/refs/heads/master.tar.gz" \
		| tar -xzC tests/nginx-tests --strip-components 1; \
	fi;
	perl tests/sanitizer-check.pl tests/nginx-tests/lib/Test/Nginx.pm

# The module's tests together with NGINX's own.
test-full: TESTS += tests/nginx-tests
test-full: test

test-examples: test-prep data-file-dd data-file-ipi
ifeq (,$(wildcard $(FULLPATH)/nginx))
	$(error Local binary must be built first (use "make install"))
else
	$(eval CMD := TEST_NGINX_BINARY="$(FULLPATH)/nginx" _51DEGREES_DD_PATH="$(FILEPATH)" _51DEGREES_IPI_PATH="$(FILEPATH_IPI)" ASAN_OPTIONS=detect_odr_violation=0 LSAN_OPTIONS=suppressions=suppressions.txt UBSAN_OPTIONS=print_stacktrace=1 prove $(FORMATTER) -v $(EXAMPLE_TESTS) :: $(DATAFILE))
ifdef _51DEGREES_TEST_OUTPUT
	$(CMD) > $(_51DEGREES_TEST_OUTPUT)
else
	$(CMD)
endif
endif

test: test-prep data-file-dd
ifeq (,$(wildcard $(FULLPATH)/nginx))
	$(error Local binary must be built first (use "make install"))
else
	$(eval CMD := TEST_NGINX_BINARY="$(FULLPATH)/nginx" TEST_NGINX_GLOBALS="$(LOAD_MODULE)" TEST_NGINX_GLOBALS_HTTP="51D_file_path $(FILEPATH);" ASAN_OPTIONS=detect_odr_violation=0 LSAN_OPTIONS=suppressions=suppressions.txt UBSAN_OPTIONS=print_stacktrace=1 prove $(FORMATTER) -v $(TESTS) :: $(DATAFILE))
ifdef _51DEGREES_TEST_OUTPUT
	$(CMD) > $(_51DEGREES_TEST_OUTPUT)
else
	$(CMD)
endif
endif
