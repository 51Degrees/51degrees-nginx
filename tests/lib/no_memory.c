/* A malloc that fails, for the tests of what the module does without memory.
 * 51degrees_memory.t builds it and loads it with LD_PRELOAD.
 *
 * It fails only while there is a file named when beside this library, so NGINX
 * starts first. The file holds the size in bytes of the allocations that fail.
 * NGINX makes an allocation of its own for what a pool block has no room for,
 * so a size can stand for one use. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void *(*next_malloc)(size_t);
static char when[4096];

__attribute__((constructor)) static void start(void) {
	Dl_info info;
	const char *slash;
	if (dladdr(when, &info) != 0 && info.dli_fname != NULL &&
		(slash = strrchr(info.dli_fname, '/')) != NULL &&
		(size_t)(slash - info.dli_fname) + sizeof("/when") <= sizeof(when)) {
		memcpy(when, info.dli_fname, (size_t)(slash - info.dli_fname));
		strcpy(when + (slash - info.dli_fname), "/when");
	}
}

static int fails(size_t size) {
	char text[32];
	ssize_t length;
	int file = when[0] != '\0' ? open(when, O_RDONLY) : -1;
	if (file == -1) {
		return 0;
	}
	length = read(file, text, sizeof(text) - 1);
	close(file);
	text[length > 0 ? length : 0] = '\0';
	return strtoul(text, NULL, 10) == size;
}

void *malloc(size_t size) {
	int error = errno;
	if (next_malloc == NULL) {
		next_malloc = (void *(*)(size_t))dlsym(RTLD_NEXT, "malloc");
	}
	if (fails(size)) {
		errno = ENOMEM;
		return NULL;
	}
	errno = error;
	return next_malloc(size);
}
