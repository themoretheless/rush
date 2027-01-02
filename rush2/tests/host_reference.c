// Only the guest allocation and path helpers used by the reference kernels.
// The fixture has bounded strings, no files are supplied by a guest.
#include <assert.h>
#include <stdint.h>
#include <string.h>
typedef struct {int64_t n; char text[1024];} String;
static String names[64];
static unsigned used;
String *rush_copy_c_string(const char *s) {
    assert(used<64 && strlen(s)<1024);
    String *result=&names[used++];
    result->n=strlen(s);
    strcpy(result->text,s);
    return result;
}
String *rush_io_string(void *data) {
    assert(!data);
    return rush_copy_c_string("");
}
char *rush_checked_path(String *s) {
    assert(s && s->n>0 && strlen(s->text)==s->n);
    return s->text;
}
