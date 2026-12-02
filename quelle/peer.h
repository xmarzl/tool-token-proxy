// Prozess-Infos über libproc: wem gehört eine lokale TCP-Verbindung, wer ist der Elternprozess.
#ifndef TP_PEER_H
#define TP_PEER_H

#include <stdint.h>

/// PID des eigenen Benutzers, dem die TCP-Verbindung lport -> fport gehört. -1 = nicht gefunden.
int tp_peer_pid(int lport, int fport, int exclude);

/// Eltern-PID, Startzeit (s, µs) und UID. 0 = ok, -1 = Prozess weg.
int tp_proc_bsd(int pid, int *ppid, uint64_t *start_s, uint64_t *start_us, unsigned *uid);

/// Pfad der ausführbaren Datei. 0 = ok.
int tp_proc_path(int pid, char *buf, int size);

/// Arbeitsordner. 0 = ok.
int tp_proc_cwd(int pid, char *buf, int size);

/// argv, je Eintrag mit \0 getrennt. Rückgabe: belegte Bytes, -1 = Fehler.
int tp_proc_args(int pid, char *buf, int size);

/// Startet `pfad` mit `argv` als eigenverantwortlichen Prozess (wie Terminal): macOS rechnet dessen
/// Dateizugriffe nicht dieser App zu. Pipes für stdin/stdout/stderr. Rückgabe: PID, -1 = Fehler.
int tp_spawn(const char *pfad, char *const argv[], char *const envp[], int *ein, int *aus, int *fehler);

/// Wartet auf das Ende. Rückgabe: Exit-Code, 128+Signal bei Abbruch, -1 = Fehler.
int tp_warten(int pid);

#endif
