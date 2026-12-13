/* hello - example ΜΙΛΗΤΟΣ (miletos) app.
 *
 * At startup it shows Thales of Miletus (40 columns wide, so it fits the
 * PinePhone screen and small serial consoles), then logs uptime each minute.
 *
 * The portrait goes to stdout, which hello.service sends to the console as
 * well as the journal; the periodic log goes to stderr (journal only).
 * See the log with:  journalctl -u hello -f
 */
#include <stdio.h>
#include <unistd.h>
#include <sys/sysinfo.h>
#include <sys/utsname.h>

static const char *const thales[] = {
    "              :;+%%%*=***+~",
    "          ;=*o%o%=**=*%@@@@#*-",
    "        ;*%#%*+==+=**~=#%%o@@@*",
    "      ;ooo*=+~+==++*+*=*%%%#@@@@",
    "      *#*==*=-: ;=%o%#*%%%#@#o#@#:",
    "     ~#+o*+*+-,.:;;;--~-+=o#@%@@@#",
    "     ##=*o%+:.  .,:,:.,--=*o#o#@@@",
    "     %@#*#o~;-++-;;::,;+++==#%%@@o",
    "     %@#=*~+%@@@@@@~*@@#@#o=*@%#@*",
    "     #@@@#-;+**%@@%:o@@%oo#%o#@@#%",
    "     ~#@#%=:  :;,.. =@o*=~+=o@###=",
    "      ~##o=*+,,,:~- +#o*-:=%#@#@*",
    "       ~@o=*o~-;;+#*o@@o*oo%%#@@;",
    "        ==oo+~+=*%@@%@#@@@%o*@@@",
    "        :o**==*#@*-:-+o%o#%o@@@~",
    "         ;#@o--+;.:;~-:;+*%@@@+",
    "          **=*+-:;;-;~-;=#@@%-",
    "          *~-oo=o+=#@@%oo%@@-",
    "        :+o+;:=@@##@@#%o%###*-:",
    "   -~~++=++~;:,:*@@@#%ooo*==#@@@#%=~;",
    "",
    "           THALES OF MILETUS",
    "                ΜΙΛΗΤΟΣ",
};

int main(void)
{
    struct utsname u;
    size_t i;

    for (i = 0; i < sizeof thales / sizeof thales[0]; i++)
        puts(thales[i]);
    if (uname(&u) == 0)
        printf("\n%s %s\n\n", u.machine, u.release);
    fflush(stdout);

    setvbuf(stderr, NULL, _IOLBF, 0);
    for (;;) {
        struct sysinfo s;
        if (sysinfo(&s) == 0)
            fprintf(stderr, "up %ld s, load %.2f\n", s.uptime, s.loads[0] / 65536.0);
        sleep(60);
    }
}
