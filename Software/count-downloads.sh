#!/bin/sh
# Zaehlt die Downloads und schreibt files/downloads.json.
#
# Laeuft AUF DEM SERVER, nicht zu Hause: gezaehlt wird aus dem
# Zugriffsprotokoll des Webservers. Damit braucht die Downloadseite kein PHP,
# keine Datenbank und keinen zusaetzlichen Dienst - sie bleibt statisch.
#
#   ./count-downloads.sh
#
# Einmal pro Stunde automatisch (crontab -e):
#   17 * * * * /home/jerry/Websites/Software/count-downloads.sh >/dev/null 2>&1
#
# Pfade bei Bedarf hier oder als Umgebungsvariable setzen:
SITE=${SITE:-/home/jerry/Websites/Software}
LOGS=${LOGS:-/var/log/nginx}
PFAD=${PFAD:-/websites/Software/files/}

set -e
ZIEL="$SITE/files/downloads.json"
# Bis wohin schon gezaehlt wurde (JJJJMMTTHHMMSS). Beginnt mit einem Punkt,
# solche Dateien liefert nginx nicht aus.
STAND="$SITE/files/.downloads-stand"

# Auch die rotierten Protokolle mitlesen, sonst fehlen die Downloads zwischen
# dem letzten Lauf und dem Wegschieben der access.log durch logrotate.
sammeln() {
    for datei in "$LOGS"/access.log*; do
        [ -f "$datei" ] || continue
        case "$datei" in
            *.gz) zcat -- "$datei" ;;
            *)    cat  -- "$datei" ;;
        esac
    done
}

# Die bisherigen Zahlen als "name<Tab>anzahl" ausgeben. Das Format ist das
# eigene von weiter unten, flach und ohne Verschachtelung - deshalb genuegt es,
# Klammern, Anfuehrungszeichen und Kommas wegzuwerfen.
alt() {
    [ -f "$ZIEL" ] || return 0
    tr -d '{}", ' < "$ZIEL" | awk -F: 'NF == 2 && $1 != "" && $2 != "" {
        print $1 "\t" $2
    }'
}

# Kombiniertes Format:  ip - - [datum] "GET /pfad HTTP/1.1" 200 1234 "ref" "ua"
#                       $1          $4      $6   $7   $8      $9
# Nur GET und nur 200: ein 206 ist eine fortgesetzte Uebertragung und wuerde
# denselben Download mehrfach zaehlen.
#
# Gezaehlt werden nur Zeilen seit dem letzten Lauf und bis vor die laufende
# Sekunde. So bleibt jeder Download gezaehlt, auch wenn die Protokolle nach
# 14 Tagen geloescht werden, und keiner zaehlt doppelt.
bis=$(date +%Y%m%d%H%M%S)
von=0
[ -f "$STAND" ] && von=$(cat "$STAND")

NEU="$ZIEL.neu"
trap 'rm -f "$NEU" "$ZIEL.tmp" "$STAND.tmp"' EXIT
sammeln | awk -v pfad="$PFAD" -v von="$von" -v bis="$bis" '
    BEGIN {
        split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", m, " ")
        for (i = 1; i <= 12; i++) monat[m[i]] = sprintf("%02d", i)
    }
    $6 == "\"GET" && $9 == 200 && index($7, pfad) == 1 {
        # [18/Dec/2026:16:07:05 -> 20261218160705
        zeit = substr($4, 9, 4) monat[substr($4, 5, 3)] substr($4, 2, 2) \
               substr($4, 14, 2) substr($4, 17, 2) substr($4, 20, 2)
        if (zeit + 0 < von + 0 || zeit + 0 >= bis + 0) next
        name = substr($7, length(pfad) + 1)
        sub(/\?.*$/, "", name)
        if (name == "" || name == "files.json" || name == "downloads.json") next
        anzahl[name]++
    }
    END {
        for (name in anzahl) print name "\t" anzahl[name]
    }
' > "$NEU"

# Allererster Lauf ohne Stand: die alten Zahlen stammen aus denselben
# Protokollen, also nicht addieren, sondern das Hoehere nehmen.
{ alt | sed 's/^/alt\t/'; sed 's/^/neu\t/' "$NEU"; } | awk -F'\t' -v erster="$von" '
    $1 == "alt" { a[$2] = $3 + 0; alle[$2] = 1 }
    $1 == "neu" { n[$2] = $3 + 0; alle[$2] = 1 }
    END {
        printf "{\n"
        erste = 1
        for (name in alle) {
            if (erster == 0) summe = (a[name] > n[name]) ? a[name] : n[name]
            else             summe = a[name] + n[name]
            if (!erste) printf ",\n"
            printf "  \"%s\": %d", name, summe
            erste = 0
        }
        printf "\n}\n"
    }
' > "$ZIEL.tmp"

echo "$bis" > "$STAND.tmp"
mv "$ZIEL.tmp" "$ZIEL"
mv "$STAND.tmp" "$STAND"
echo "downloads.json geschrieben:"
cat "$ZIEL"
