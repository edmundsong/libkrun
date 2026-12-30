#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <unistd.h>

int main(void)
{
    const char *proxy_ip = "10.240.252.16";
    const int proxy_port = 912;
    struct sockaddr_in proxy = {0};
    char response[512];
    ssize_t received;
    int fd;

    printf("TDX_SHIM_SMOKE_BEGIN\n");
    fflush(stdout);

    /* musl sets SOCK_CLOEXEC in socket(); the TSI kernel hook checks the
     * unflagged socket type, so issue the raw syscall. */
    fd = syscall(SYS_socket, AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        printf("TDX_SHIM_TSI_CONNECT_FAILED: socket: %s\n", strerror(errno));
        fflush(stdout);
        return 1;
    }

    proxy.sin_family = AF_INET;
    proxy.sin_port = htons(proxy_port);
    if (inet_pton(AF_INET, proxy_ip, &proxy.sin_addr) != 1) {
        printf("TDX_SHIM_TSI_CONNECT_FAILED: invalid proxy address\n");
        fflush(stdout);
        close(fd);
        return 1;
    }

    if (connect(fd, (struct sockaddr *)&proxy, sizeof(proxy)) != 0) {
        printf("TDX_SHIM_TSI_CONNECT_FAILED: connect: %s\n", strerror(errno));
        fflush(stdout);
        close(fd);
        return 1;
    }

    {
        const char request[] =
            "CONNECT example.com:443 HTTP/1.1\r\n"
            "Host: example.com:443\r\n\r\n";
        if (write(fd, request, sizeof(request) - 1) != (ssize_t)(sizeof(request) - 1)) {
            printf("TDX_SHIM_TSI_CONNECT_FAILED: write: %s\n", strerror(errno));
            fflush(stdout);
            close(fd);
            return 1;
        }
    }

    received = read(fd, response, sizeof(response) - 1);
    close(fd);
    if (received <= 0) {
        printf("TDX_SHIM_TSI_CONNECT_FAILED: read: %s\n",
               received < 0 ? strerror(errno) : "eof");
        fflush(stdout);
        return 1;
    }
    response[received] = '\0';
    {
        char *newline = strpbrk(response, "\r\n");
        if (newline != NULL) {
            *newline = '\0';
        }
    }

    printf("TDX_SHIM_PROXY_RESPONSE: %s\n", response);
    if (strstr(response, " 200 ") == NULL) {
        printf("proxy did not establish tunnel\n");
        fflush(stdout);
        return 1;
    }

    {
        FILE *result = fopen("/tdx-smoke-result", "w");
        if (result == NULL) {
            printf("TDX_SHIM_TSI_CONNECT_FAILED: result: %s\n", strerror(errno));
            fflush(stdout);
            return 1;
        }
        fputs("TDX_SHIM_SMOKE_OK\n", result);
        fclose(result);
    }

    printf("TDX_SHIM_SMOKE_OK\n");
    fflush(stdout);
    return 0;
}
