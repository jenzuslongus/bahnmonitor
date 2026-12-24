# Daten laden und aufbereiten ---------------------------------------------
# Liest den Export von `bahnmonitor.py --linie <id> daten --out <dir>`.

suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(tidyr)
  library(lubridate)
})

TZ <- "Europe/Berlin"

# Schwelle für "pünktlich": NRW-Definition (verspätet ab 4 Minuten)
SCHWELLE_NRW <- 4
SCHWELLE_DB <- 6

KATEGORIEN <- c(
  puenktlich = "pünktlich (unter 4 Min)",
  leicht     = "4–9 Min zu spät",
  deutlich   = "10–29 Min zu spät",
  stark      = "30 Min und mehr",
  teil       = "Teilausfall",
  ausfall    = "ausgefallen oder Bus"
)
# Kurzformen für Kacheln
KATEGORIEN_KURZ <- c(puenktlich = "pünktlich", leicht = "4–9 Min zu spät", deutlich = "10–29 Min zu spät",
                     stark = "ab 30 Min zu spät", teil = "Teilausfall", ausfall = "Ausfall oder Bus")

FARBEN <- c(
  puenktlich = "#2E6DB4",
  leicht     = "#F3C14B",
  deutlich   = "#E3782A",
  stark      = "#A6311B",
  teil       = "#7A4FB5",
  ausfall    = "#16181D"
)

# Angaben zur Linie; bm_laden() überschreibt sie mit den Werten aus meta.json
LINIE <- list(id = "rb31", linie = "RB31", beiname = "", betreiber = "RheinRuhrBahn",
              a = "Xanten", b = "Duisburg Hbf")
RICHTUNG <- c(hin = "Xanten → Duisburg Hbf", rueck = "Duisburg Hbf → Xanten")
strecke_text <- function() paste(LINIE$a, "↔", LINIE$b)

# Zuordnung der RIS-Kundengründe zu Verantwortungsbereichen.
# Grobe Einordnung nach dem gemeldeten Grund, keine amtliche Schuldzuweisung.
ZUSTAENDIG <- c(
  "17" = "infra", "18" = "infra", "31" = "infra", "33" = "infra", "34" = "infra",
  "35" = "infra", "38" = "infra", "40" = "infra", "41" = "infra", "42" = "infra", "54" = "infra",
  "64" = "infra",
  "21" = "betrieb", "43" = "betrieb", "44" = "betrieb", "45" = "betrieb",
  "46" = "betrieb", "48" = "betrieb", "56" = "betrieb", "57" = "betrieb", "58" = "betrieb",
  "25" = "evu", "32" = "evu", "36" = "evu", "47" = "evu", "49" = "evu", "50" = "evu",
  "51" = "evu", "61" = "evu", "69" = "evu",
  "02" = "extern", "03" = "extern", "05" = "extern", "06" = "extern", "07" = "extern",
  "08" = "extern", "09" = "extern", "10" = "extern", "11" = "extern", "15" = "extern",
  "16" = "extern", "19" = "extern", "22" = "extern", "28" = "extern", "52" = "extern",
  "53" = "extern", "59" = "extern", "60" = "extern", "65" = "extern", "66" = "extern",
  "67" = "extern", "68" = "extern"
)
ZUSTAENDIG_TEXT <- c(
  infra = "Infrastruktur (DB InfraGO)",
  betrieb = "Betriebsablauf",
  evu = "Betreiber",
  extern = "Äußere Einflüsse"
)

# Welche Ist-Zeiten einer Fahrt passen zusammen? Die DB meldet manchmal Zeiten, die sich
# widersprechen (Zug wäre in Rheinberg früher als in Alpen). Behalten wird die am besten
# belegte Folge von Halten, in der die Zeit vorwärts läuft und kein Abschnitt schneller als
# in der halben Planfahrzeit gefahren wird. Gemeldete Zeiten (REAL) zählen mehr als
# Prognosen. Der Startbahnhof hat keinen Vorrang: gerade dort bleibt manchmal eine alte
# Prognose stehen. Eingabe in Reihenfolge der Soll-Zeit.
plausibel <- function(ist, soll, zeitart) {
  n <- length(ist)
  if (n < 2) return(rep(TRUE, n))
  i <- as.numeric(ist) / 60; s <- as.numeric(soll) / 60
  gewicht <- ifelse(zeitart %in% "REAL", 3, ifelse(zeitart %in% "PREVIEW", 1, 0.3))
  if (all(diff(i) >= pmax(0, 0.5 * diff(s) - 1))) return(rep(TRUE, n))   # Normalfall
  summe <- gewicht; vorher <- rep(NA_integer_, n)
  for (b in 2:n) for (a in seq_len(b - 1)) {
    passt <- i[b] - i[a] >= max(0, 0.5 * (s[b] - s[a]) - 1)   # 1 Min Rundung
    if (passt && summe[a] + gewicht[b] > summe[b]) {
      summe[b] <- summe[a] + gewicht[b]; vorher[b] <- a
    }
  }
  behalten <- rep(FALSE, n); k <- which.max(summe)
  while (!is.na(k)) { behalten[k] <- TRUE; k <- vorher[k] }
  behalten
}

bm_laden <- function(dir) {
  ct <- cols(.default = col_character())
  fahrten <- read_csv(file.path(dir, "fahrten.csv"), col_types = ct, progress = FALSE)
  halte <- read_csv(file.path(dir, "halte.csv"), col_types = ct, progress = FALSE)
  gruende <- read_csv(file.path(dir, "gruende.csv"), col_types = ct, progress = FALSE)
  strecke <- read_csv(file.path(dir, "strecke.csv"), col_types = ct, progress = FALSE) |>
    mutate(pos = as.integer(pos)) |> arrange(pos)
  stopnamen <- read_csv(file.path(dir, "haltestellen.csv"), col_types = ct, progress = FALSE)
  meta <- jsonlite::read_json(file.path(dir, "meta.json"))
  if (!is.null(meta$linie)) {
    l <- meta$linie
    LINIE <<- modifyList(LINIE, l[c("id", "linie", "beiname", "betreiber", "a", "b")[
      c("id", "linie", "beiname", "betreiber", "a", "b") %in% names(l)]])
    if (!is.null(l$richtungen)) RICHTUNG <<- c(hin = l$richtungen$hin, rueck = l$richtungen$rueck)
  }
  ZUSTAENDIG_TEXT[["evu"]] <<- paste0("Betreiber (", LINIE$betreiber, ")")

  # ISO-Zeiten mit Offset, z. B. "2026-12-18T07:01+01:00"
  zt <- function(x) {
    ok <- !is.na(x) & nzchar(x)
    out <- rep(as.POSIXct(NA, tz = TZ), length(x))
    if (any(ok)) {
      out[ok] <- with_tz(as.POSIXct(sub(":(\\d\\d)$", "\\1", x[ok]),
                                    format = "%Y-%m-%dT%H:%M%z", tz = "UTC"), TZ)
    }
    out
  }
  num <- function(x) suppressWarnings(as.integer(x))

  fahrten <- fahrten |>
    mutate(
      datum = as.Date(datum),   # Betriebstag: Fahrten vor 3 Uhr zählen zum Vortag (macht der Tracker)
      across(c(soll_ab, ist_ab, soll_an, ist_an, ende_soll, ende_ist, start_soll, start_ist), zt),
      across(c(versp_ab, versp_an, versp_ende, versp_start), num),
      abgeschlossen = abgeschlossen == "1",
      richtung_text = unname(RICHTUNG[richtung]),
      abfahrt_hhmm = format(soll_ab, "%H:%M"),
      # Stunde im Betriebstag: 00:08 Uhr nach Mitternacht ist Stunde 24
      stunde = hour(soll_ab) + 24 * as.integer(as.Date(soll_ab, tz = TZ) - datum),
      wochentag = wday(datum, week_start = 1),
      werktag = wochentag <= 5,
      kat = case_when(
        status %in% c("ausgefallen", "ersatzverkehr") ~ "ausfall",
        status %in% c("teilausfall_ziel", "teilausfall_start") ~ "teil",
        status == "angekommen" & versp_an < SCHWELLE_NRW ~ "puenktlich",
        status == "angekommen" & versp_an < 10 ~ "leicht",
        status == "angekommen" & versp_an < 30 ~ "deutlich",
        status == "angekommen" ~ "stark",
        TRUE ~ NA_character_
      ),
      kat = factor(kat, levels = names(KATEGORIEN))
    )

  halte <- halte |>
    mutate(pos = num(pos), soll = zt(soll), ist = zt(ist), ausfall = ausfall == "1") |>
    left_join(stopnamen, by = "eva") |>
    arrange(trip_key, soll, art == "ab") |>
    group_by(trip_key, bekannt = !is.na(ist)) |>
    mutate(plausibel = if (bekannt[1]) plausibel(ist, soll, zeitart) else NA) |>
    ungroup() |> select(-bekannt)

  # Abfahrt am Start: nur eine Prognose, die spätere Meldungen widerlegen?
  ueberholt <- halte |> filter(art == "ab", !plausibel, zeitart != "REAL") |>
    distinct(trip_key, soll_ab = soll) |> mutate(ab_ueberholt = TRUE)
  if (is.null(fahrten$quelle_ab)) fahrten$quelle_ab <- NA_character_
  fahrten <- fahrten |> left_join(ueberholt, by = c("trip_key", "soll_ab")) |>
    mutate(ab_ueberholt = coalesce(ab_ueberholt, FALSE))

  gruende <- gruende |>
    mutate(code = sprintf("%02d", suppressWarnings(as.integer(code))),
           code = ifelse(code == "NA", NA, code),
           bereich = unname(ZUSTAENDIG[code]))

  list(fahrten = fahrten, halte = halte, gruende = gruende, strecke = strecke,
       meta = meta, testdaten = isTRUE(meta$testdaten))
}

# Nur abgeschlossene Fahrten mit eindeutigem Ergebnis
auswertbar <- function(f) filter(f, abgeschlossen, !is.na(kat))

# Kennzahlen für einen Zeitraum -------------------------------------------
kennzahlen <- function(f) {
  f <- auswertbar(f)
  n <- nrow(f)
  angekommen <- f |> filter(status %in% c("angekommen", "teilausfall_start"), !is.na(versp_an))
  list(
    n = n,
    puenktlich = sum(f$kat == "puenktlich"),
    anteil_fahrgast = if (n) mean(f$kat == "puenktlich") else NA,
    anteil_offiziell = if (nrow(angekommen)) mean(angekommen$versp_an < SCHWELLE_NRW) else NA,
    anteil_db = if (nrow(angekommen)) mean(angekommen$versp_an < SCHWELLE_DB) else NA,
    ausfall = sum(f$kat == "ausfall"),
    teil = sum(f$kat == "teil"),
    teil_ziel = sum(f$status == "teilausfall_ziel"),
    teil_start = sum(f$status == "teilausfall_start"),
    bus = sum(f$status == "ersatzverkehr"),
    versp_summe_min = sum(pmax(angekommen$versp_an, 0), na.rm = TRUE),
    versp_mittel = if (nrow(angekommen)) mean(angekommen$versp_an) else NA,
    versp_max = if (nrow(angekommen)) max(angekommen$versp_an) else NA,
    pro_kategorie = table(f$kat)
  )
}

# Zahlen deutsch formatieren
zahl <- function(x, digits = 0) formatC(x, format = "f", digits = digits, big.mark = ".", decimal.mark = ",")
prozent <- function(x, digits = 0) paste0(zahl(100 * x, digits), " %")
datum_lang <- function(d) {
  monate <- c("Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August",
              "September", "Oktober", "November", "Dezember")
  paste0(day(d), ". ", monate[month(d)], " ", year(d))
}
