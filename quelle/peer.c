#include "peer.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <spawn.h>
#include <sys/wait.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc_info.h>
#include <sys/sysctl.h>
#include <unistd.h>

static int hat_verbindung(pid_t pid, int lport, int fport) {
    int groesse = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (groesse <= 0) return 0;
    struct proc_fdinfo *fds = malloc((size_t)groesse);
    if (!fds) return 0;
    groesse = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, groesse);
    int anzahl = groesse > 0 ? groesse / (int)PROC_PIDLISTFD_SIZE : 0;
    int gefunden = 0;
    for (int i = 0; i < anzahl && !gefunden; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
        struct socket_fdinfo si;
        if (proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO, &si, PROC_PIDFDSOCKETINFO_SIZE)
            != PROC_PIDFDSOCKETINFO_SIZE) continue;
        if (si.psi.soi_kind != SOCKINFO_TCP) continue;
        struct in_sockinfo *in = &si.psi.soi_proto.pri_tcp.tcpsi_ini;
        // Ports stehen in Netzwerk-Byte-Reihenfolge (wie in lsof)
        if (ntohs((uint16_t)in->insi_lport) == lport && ntohs((uint16_t)in->insi_fport) == fport) gefunden = 1;
    }
    free(fds);
    return gefunden;
}

int tp_peer_pid(int lport, int fport, int exclude) {
    int bytes = proc_listpids(PROC_UID_ONLY, getuid(), NULL, 0);
    if (bytes <= 0) return -1;
    bytes += 64 * (int)sizeof(pid_t);
    pid_t *pids = malloc((size_t)bytes);
    if (!pids) return -1;
    bytes = proc_listpids(PROC_UID_ONLY, getuid(), pids, bytes);
    int anzahl = bytes > 0 ? bytes / (int)sizeof(pid_t) : 0;
    int ergebnis = -1;
    for (int i = 0; i < anzahl; i++) {
        if (pids[i] <= 0 || pids[i] == exclude) continue;
        if (hat_verbindung(pids[i], lport, fport)) { ergebnis = pids[i]; break; }
    }
    free(pids);
    return ergebnis;
}

int tp_proc_bsd(int pid, int *ppid, uint64_t *start_s, uint64_t *start_us, unsigned *uid) {
    struct proc_bsdinfo bi;
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bi, PROC_PIDTBSDINFO_SIZE) != PROC_PIDTBSDINFO_SIZE) return -1;
    *ppid = (int)bi.pbi_ppid;
    *start_s = bi.pbi_start_tvsec;
    *start_us = bi.pbi_start_tvusec;
    *uid = bi.pbi_uid;
    return 0;
}

int tp_proc_path(int pid, char *buf, int size) {
    return proc_pidpath(pid, buf, (uint32_t)size) > 0 ? 0 : -1;
}

int tp_proc_cwd(int pid, char *buf, int size) {
    struct proc_vnodepathinfo vpi;
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vpi, sizeof(vpi)) != (int)sizeof(vpi)) return -1;
    strlcpy(buf, vpi.pvi_cdir.vip_path, (size_t)size);
    return 0;
}

int tp_proc_args(int pid, char *buf, int size) {
    int mib[3] = {CTL_KERN, KERN_ARGMAX, 0};
    int argmax = 0;
    size_t laenge = sizeof(argmax);
    if (sysctl(mib, 2, &argmax, &laenge, NULL, 0) != 0 || argmax <= 0) return -1;
    char *roh = malloc((size_t)argmax);
    if (!roh) return -1;
    int mib2[3] = {CTL_KERN, KERN_PROCARGS2, pid};
    laenge = (size_t)argmax;
    if (sysctl(mib2, 3, roh, &laenge, NULL, 0) != 0 || laenge < sizeof(int)) { free(roh); return -1; }
    int argc = 0;
    memcpy(&argc, roh, sizeof(argc));
    char *p = roh + sizeof(argc), *ende = roh + laenge;
    while (p < ende && *p) p++;   // Pfad der ausführbaren Datei
    while (p < ende && !*p) p++;  // Füll-Nullen
    int aus = 0;
    for (int i = 0; i < argc && p < ende; i++) {
        size_t l = strnlen(p, (size_t)(ende - p));
        if (aus + (int)l + 1 > size) break;
        memcpy(buf + aus, p, l);
        aus += (int)l;
        buf[aus++] = 0;
        p += l + 1;
    }
    free(roh);
    return aus;
}

extern char **environ;
// Nicht öffentlich, von Terminal, iTerm2 und LLDB genutzt. Weak: fehlt sie, läuft der Start ohne.
extern int responsibility_spawnattrs_setdisclaim(posix_spawnattr_t *attrs, int disclaim) __attribute__((weak_import));

static void zu(int *fds, int n) {
    for (int i = 0; i < n; i++) if (fds[i] >= 0) close(fds[i]);
}

int tp_spawn(const char *pfad, char *const argv[], char *const envp[], int *ein, int *aus, int *fehler) {
    int p[6] = {-1, -1, -1, -1, -1, -1};
    if (pipe(p) || pipe(p + 2) || pipe(p + 4)) { zu(p, 6); return -1; }
    for (int i = 0; i < 6; i++) fcntl(p[i], F_SETFD, FD_CLOEXEC);
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, p[0], 0);
    posix_spawn_file_actions_adddup2(&fa, p[3], 1);
    posix_spawn_file_actions_adddup2(&fa, p[5], 2);
    posix_spawnattr_t at;
    posix_spawnattr_init(&at);
    posix_spawnattr_setflags(&at, POSIX_SPAWN_CLOEXEC_DEFAULT);  // nur 0, 1, 2 erben
    if (responsibility_spawnattrs_setdisclaim) responsibility_spawnattrs_setdisclaim(&at, 1);
    pid_t pid = -1;
    int r = posix_spawn(&pid, pfad, &fa, &at, argv, envp ? envp : environ);
    posix_spawn_file_actions_destroy(&fa);
    posix_spawnattr_destroy(&at);
    close(p[0]); close(p[3]); close(p[5]);
    if (r != 0) { close(p[1]); close(p[2]); close(p[4]); return -1; }
    *ein = p[1];
    *aus = p[2];
    *fehler = p[4];
    return pid;
}

int tp_warten(int pid) {
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) return -1;
    }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return -1;
}
