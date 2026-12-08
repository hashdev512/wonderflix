#include <glib.h>

#include <cerrno>
#include <climits>
#include <cstdlib>
#include <cstring>

#include "my_application.h"

static constexpr char kAfterUpdatePrefix[] = "--after-update=";

// Dopo un aggiornamento la vecchia versione avvia la nuova con
// --after-update=<pid> e poi esce. Finché la vecchia è viva resta registrata
// su D-Bus con lo stesso ID: la nuova la attiverebbe e uscirebbe subito
// (istanza unica), lasciando l'utente senza app. Quindi si aspetta che quel
// processo sparisca da /proc, controllando ogni 100 ms per al massimo 10 s.
// Restituisce FALSE se dopo 10 s è ancora vivo.
static gboolean wait_for_process_exit(const char* pid_text) {
  char* end = nullptr;
  errno = 0;
  long pid = strtol(pid_text, &end, 10);
  if (errno != 0 || end == pid_text || *end != '\0' || pid <= 0 ||
      pid > INT_MAX) {
    g_warning("--after-update: PID non valido: %s", pid_text);
    return TRUE;
  }
  g_autofree gchar* proc_dir = g_strdup_printf("/proc/%ld", pid);
  for (int i = 0; i < 100; i++) {
    if (!g_file_test(proc_dir, G_FILE_TEST_EXISTS)) return TRUE;
    g_usleep(100 * 1000);
  }
  g_warning("--after-update: il processo %ld è ancora attivo dopo 10 s", pid);
  return FALSE;
}

int main(int argc, char** argv) {
  // Si toglie --after-update=<pid> dagli argomenti: a Dart non serve.
  // Se la vecchia versione è ancora viva dopo l'attesa, questa istanza non
  // si registra su D-Bus (G_APPLICATION_NON_UNIQUE): attivare la vecchia e
  // uscire lascerebbe l'utente senza la versione nuova, mentre così una
  // finestra si apre sempre.
  gboolean non_unique = FALSE;
  int out = 1;
  for (int i = 1; i < argc; i++) {
    if (strncmp(argv[i], kAfterUpdatePrefix, strlen(kAfterUpdatePrefix)) ==
        0) {
      if (!wait_for_process_exit(argv[i] + strlen(kAfterUpdatePrefix))) {
        non_unique = TRUE;
      }
      continue;
    }
    argv[out++] = argv[i];
  }
  argv[out] = nullptr;
  argc = out;

  g_autoptr(MyApplication) app = my_application_new(non_unique);
  return g_application_run(G_APPLICATION(app), argc, argv);
}
