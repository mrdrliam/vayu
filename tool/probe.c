#include <stdio.h>
extern char *CGoInvoke(char *);
extern void CGoFree(char *);
int main(void) {
    char request[100000];
    while (fgets(request, sizeof(request), stdin)) {
        char *response = CGoInvoke(request);
        if (!response) return 1;
        puts(response);
        fflush(stdout);
        CGoFree(response);
    }
    return 0;
}
