#ifndef FLUTTER_MY_APPLICATION_H_
#define FLUTTER_MY_APPLICATION_H_

#include <gtk/gtk.h>

G_DECLARE_FINAL_TYPE(MyApplication,
                     my_application,
                     MY,
                     APPLICATION,
                     GtkApplication)

/**
 * my_application_new:
 * @non_unique: TRUE per non registrarsi su D-Bus come istanza unica (dopo un
 * aggiornamento, se la vecchia versione è ancora viva).
 *
 * Creates a new Flutter-based application.
 *
 * Returns: a new #MyApplication.
 */
MyApplication* my_application_new(gboolean non_unique);

#endif  // FLUTTER_MY_APPLICATION_H_
