# Grafiken für Website, Social Media und Shiny ----------------------------

suppressPackageStartupMessages({
  library(ggplot2)
  library(scales)
})

TINTE <- "#16181D"
GRAU <- "#5A5F6B"
RAHMEN <- "#DAD8D0"
GRUND <- "#FFFFFF"
MONAT_KURZ <- c("Jan", "Feb", "Mär", "Apr", "Mai", "Jun", "Jul", "Aug", "Sep", "Okt", "Nov", "Dez")
monat_label <- function(x, jahr = TRUE) paste0(MONAT_KURZ[month(x)], if (jahr) paste0(" ", year(x)) else "")
SKALA_SCHLECHT <- c("#FCEBD9", "#F6C08E", "#EC8A45", "#C55A1E", "#7E2E10")

schrift <- function() {
  ok <- tryCatch(any(grepl("^Inter$", systemfonts::system_fonts()$family)), error = function(e) FALSE)
  if (ok) "Inter" else "sans"
}
SCHRIFT <- schrift()

# Legende im Diagramm (unten rechts ist bei absteigenden Balken Platz); läuft mit ggplot2 3.4 und 3.5+
legende_innen <- function(pos) {
  if (utils::packageVersion("ggplot2") >= "3.5.0")
    theme(legend.position = "inside", legend.position.inside = pos, legend.justification = pos)
  else theme(legend.position = pos, legend.justification = pos)
}

thema <- function(base = 13) {
  theme_minimal(base_size = base, base_family = SCHRIFT) +
    theme(
      plot.background = element_rect(fill = GRUND, colour = NA),
      panel.grid.minor = element_blank(),
      panel.grid.major = element_line(colour = "#ECEAE3"),
      axis.text = element_text(colour = GRAU),
      axis.title = element_text(colour = GRAU, size = rel(0.9)),
      plot.title = element_text(face = "bold", colour = TINTE, size = rel(1.3)),
      plot.subtitle = element_text(colour = GRAU),
      plot.caption = element_text(colour = GRAU, hjust = 0, size = rel(0.8)),
      plot.title.position = "plot", plot.caption.position = "plot",
      legend.position = "top", legend.justification = "left",
      legend.title = element_blank(), legend.text = element_text(colour = TINTE),
      plot.margin = margin(12, 16, 12, 12)
    )
}

# 1 Waffel: 100 Punkte -----------------------------------------------------
auf_100 <- function(counts) {
  anteil <- counts / sum(counts) * 100
  basis <- floor(anteil)
  rest <- 100 - sum(basis)
  if (rest > 0) basis[order(anteil - basis, decreasing = TRUE)[seq_len(rest)]] <-
    basis[order(anteil - basis, decreasing = TRUE)[seq_len(rest)]] + 1
  basis
}

grafik_waffel <- function(f, spalten = 10, hintergrund = GRUND, punkt = 1) {
  k <- table(factor(auswertbar(f)$kat, levels = names(KATEGORIEN)))
  n100 <- auf_100(as.numeric(k))
  d <- data.frame(kat = factor(rep(names(KATEGORIEN), n100), levels = names(KATEGORIEN)))
  d$i <- seq_len(nrow(d)) - 1
  d$x <- d$i %% spalten
  d$y <- -(d$i %/% spalten)
  ggplot(d, aes(x, y, colour = kat)) +
    geom_point(size = 9 * punkt) +
    scale_colour_manual(values = FARBEN, labels = KATEGORIEN, drop = FALSE) +
    coord_equal() +
    theme_void(base_family = SCHRIFT) +
    theme(legend.position = "none", plot.background = element_rect(fill = hintergrund, colour = NA))
}

# 2 Monatsverlauf ----------------------------------------------------------
grafik_monate <- function(f, ziel = NA) {
  d <- auswertbar(f) |>
    mutate(monat = floor_date(datum, "month")) |>
    group_by(monat) |>
    summarise(p = mean(kat == "puenktlich"), n = n(), .groups = "drop") |>
    mutate(letzter = monat == max(monat))
  g <- ggplot(d, aes(monat, p, fill = letzter)) +
    geom_col(width = 25) +
    geom_text(aes(label = prozent(p)), vjust = -0.6, family = SCHRIFT, size = 4, colour = TINTE) +
    scale_fill_manual(values = c(`FALSE` = "#2E6DB4", `TRUE` = TINTE), guide = "none") +
    scale_x_date(labels = monat_label, breaks = d$monat) +
    scale_y_continuous(labels = percent_format(), limits = c(0, 1), expand = expansion(c(0, 0.02))) +
    labs(x = NULL, y = NULL) +
    thema() + theme(panel.grid.major.x = element_blank())
  if (!is.na(ziel)) {
    g <- g + geom_hline(yintercept = ziel, linetype = "dashed", colour = TINTE) +
      annotate("text", x = min(d$monat), y = ziel, label = paste("Ziel", prozent(ziel)),
               vjust = -0.5, hjust = 0, family = SCHRIFT, size = 3.6)
  }
  g
}

# 3 Kalender ---------------------------------------------------------------
grafik_kalender <- function(f, wochen = 13) {
  ende <- max(f$datum)
  start <- floor_date(ende - weeks(wochen - 1), "week", week_start = 1)
  tage <- data.frame(datum = seq(start, ceiling_date(ende, "week", week_start = 1) - 1, by = "day"))
  d <- auswertbar(f) |>
    group_by(datum) |>
    summarise(schlecht = mean(kat != "puenktlich"), n = n(), .groups = "drop")
  d <- tage |> left_join(d, by = "datum") |>
    mutate(woche = floor_date(datum, "week", week_start = 1),
           tag = factor(wday(datum, week_start = 1), 1:7, c("Mo", "Di", "Mi", "Do", "Fr", "Sa", "So")),
           stufe = cut(schlecht, c(-Inf, .3, .45, .6, .75, Inf),
                       labels = c("unter 30 %", "30–45 %", "45–60 %", "60–75 %", "über 75 %")))
  monate <- d |> filter(day(datum) <= 7, tag == "Mo")
  ggplot(d, aes(woche, tag)) +
    geom_tile(aes(fill = stufe), colour = GRUND, linewidth = 1.2, width = 6.2) +
    geom_text(data = monate, aes(woche, 0.2, label = monat_label(datum, FALSE)), family = SCHRIFT,
              size = 3.5, colour = GRAU, hjust = 0.3) +
    scale_fill_manual(values = setNames(SKALA_SCHLECHT, levels(d$stufe)), na.value = "#F5F4EF",
                      drop = FALSE, na.translate = FALSE) +
    scale_y_discrete(limits = rev(c("Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"))) +
    expand_limits(y = 0) +
    labs(x = NULL, y = NULL, subtitle = "Anteil der Fahrten, die ausfielen, nicht durchfuhren oder 4 Minuten und mehr zu spät kamen") +
    thema() +
    theme(axis.text.x = element_blank(), panel.grid = element_blank(),
          legend.key.size = unit(14, "pt"))
}

# 4 Stunde × Wochentag -----------------------------------------------------
grafik_stunden <- function(f) {
  d <- auswertbar(f) |>
    filter(!is.na(stunde)) |>
    group_by(tag = wochentag, stunde) |>
    summarise(wert = mean(kat != "puenktlich"), n = n(), .groups = "drop") |>
    mutate(tag = factor(tag, 1:7, c("Mo", "Di", "Mi", "Do", "Fr", "Sa", "So")))
  ggplot(d, aes(factor(stunde), tag, fill = wert)) +
    scale_x_discrete(labels = function(x) as.integer(x) %% 24) +
    geom_tile(colour = GRUND, linewidth = 1) +
    scale_fill_gradientn(colours = SKALA_SCHLECHT, limits = c(0, 1), labels = percent_format(),
                         name = NULL) +
    scale_y_discrete(limits = rev(c("Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"))) +
    labs(x = "Abfahrtsstunde am Startbahnhof", y = NULL,
         subtitle = "Farbe = Anteil der Fahrten mit Problemen (Ausfall, Teilausfall, ab 4 Min verspätet)") +
    thema() + theme(panel.grid = element_blank(), legend.key.width = unit(40, "pt"))
}

# 5 Unzuverlässigste Verbindungen (Tabelle) --------------------------------
tabelle_verbindungen <- function(f, n_min = 8, top = 10) {
  auswertbar(f) |>
    group_by(Richtung = richtung_text, Abfahrt = abfahrt_hhmm) |>
    summarise(
      Fahrten = n(),
      `pünktlich` = mean(kat == "puenktlich"),
      ausgefallen = sum(kat == "ausfall"),
      `nur Teilstrecke` = sum(kat == "teil"),
      `Ø Verspätung` = mean(versp_an[status == "angekommen"], na.rm = TRUE),
      .groups = "drop") |>
    filter(Fahrten >= n_min) |>
    arrange(`pünktlich`, desc(`Ø Verspätung`)) |>
    slice_head(n = top) |>
    mutate(`pünktlich` = prozent(`pünktlich`), `Ø Verspätung` = paste(zahl(`Ø Verspätung`), "Min")) |>
    select(Abfahrt, Richtung, Fahrten, `pünktlich`, ausgefallen, `nur Teilstrecke`, `Ø Verspätung`)
}

# 6 Pünktlichkeit je Bahnhof -----------------------------------------------
grafik_bahnhoefe <- function(d) {
  f <- auswertbar(d$fahrten)
  h <- d$halte |>
    filter(trip_key %in% f$trip_key, art == "ab" | pos %in% range(d$strecke$pos),
           !plausibel %in% FALSE) |>   # widersprüchliche Zeiten weglassen, nicht als verspätet zählen
    left_join(select(f, trip_key, richtung, kat), by = "trip_key") |>
    filter(!is.na(pos)) |>
    mutate(versp = as.numeric(difftime(ist, soll, units = "mins")),
           ok = !ausfall & !is.na(versp) & versp < SCHWELLE_NRW & kat != "ausfall") |>
    group_by(richtung, pos, name) |>
    summarise(p = mean(ok), n = n(), .groups = "drop") |>
    mutate(richtung = unname(RICHTUNG[richtung]))
  ord <- d$strecke$name
  ggplot(h, aes(p, factor(name, levels = rev(ord)))) +
    geom_col(fill = "#2E6DB4", width = 0.65) +
    geom_text(aes(label = prozent(p)), hjust = -0.15, family = SCHRIFT, size = 3.6) +
    facet_wrap(~richtung) +
    scale_x_continuous(labels = percent_format(), limits = c(0, 1.1), breaks = seq(0, 1, .25)) +
    labs(x = NULL, y = NULL,
         subtitle = "Anteil der Fahrten, die hier fuhren und weniger als 4 Minuten zu spät waren (Ausfälle zählen als unpünktlich)") +
    thema() + theme(panel.grid.major.y = element_blank(),
                    strip.text = element_text(face = "bold", size = 13, hjust = 0))
}

# 7 Bildfahrplan (Tagesansicht) --------------------------------------------
# Lage der Halte auf der y-Achse: Fahrzeit ab Xanten laut Fahrplan (Median),
# damit nahe beieinander liegende Halte auch nah beieinander gezeichnet werden.
# Optional: Datei mit echten Kilometern (Spalten eva, km), Pfad in BM_STRECKE_KM.
strecke_lage <- function(d) {
  st <- d$strecke
  km_datei <- Sys.getenv("BM_STRECKE_KM", "")
  if (nzchar(km_datei) && file.exists(km_datei)) {
    km <- readr::read_csv(km_datei, col_types = "cd", progress = FALSE)
    st <- st |> left_join(km, by = "eva") |> mutate(y = km - min(km, na.rm = TRUE))
    if (!anyNA(st$y)) return(mutate(st, einheit = "km"))
  }
  f <- d$fahrten |> filter(richtung == "hin", status == "angekommen")
  h <- d$halte |> filter(trip_key %in% f$trip_key, !is.na(soll), !is.na(pos)) |>
    group_by(trip_key) |>
    mutate(min = as.numeric(difftime(soll, min(soll), units = "mins")), voll = n_distinct(pos)) |>
    ungroup() |> filter(voll == nrow(st))
  if (!nrow(h)) return(mutate(st, y = pos, einheit = "Halt"))
  lage <- h |> group_by(pos) |> summarise(y = median(min), .groups = "drop")
  st |> left_join(lage, by = "pos") |>
    mutate(y = ifelse(is.na(y), approx(pos[!is.na(y)], y[!is.na(y)], pos, rule = 2)$y, y),
           einheit = "min")
}

# Zeitpunkt des Exports = "jetzt" für fahrende Züge
export_zeit <- function(d) {
  z <- suppressWarnings(ymd_hms(d$meta$erzeugt, quiet = TRUE))
  if (is.na(z)) Sys.time() else with_tz(z, TZ)
}

kat_aus_minuten <- function(m) {
  case_when(m < SCHWELLE_NRW ~ "puenktlich", m < 10 ~ "leicht", m < 30 ~ "deutlich", TRUE ~ "stark")
}

# Bildfahrplan eines Tages. legende/achse = FALSE für die Webseite, wo Legende
# und Haltenamen außerhalb des scrollbaren Bildes stehen.
grafik_bildfahrplan <- function(d, tag, von = NULL, bis = NULL, jetzt = export_zeit(d),
                                legende = TRUE) {
  f <- d$fahrten |> filter(datum == tag)
  st <- strecke_lage(d)
  h <- d$halte |> filter(trip_key %in% f$trip_key, !is.na(pos)) |>
    left_join(select(f, trip_key, kat, status), by = "trip_key") |>
    left_join(select(st, pos, y), by = "pos") |>
    arrange(trip_key, soll)
  if (!nrow(h)) return(NULL)
  # an Moers u. a. kann es Ankunft und Abfahrt geben: je Halt einen Punkt
  h <- h |> mutate(kat = as.character(kat)) |>
    # Endet ein Zug vorzeitig, ist dort die Abfahrt ausgefallen, die Ankunft aber gemeldet:
    # dann zählt die Zeile mit Ist-Zeit.
    group_by(trip_key, pos) |> arrange(is.na(ist), art != "ab", .by_group = TRUE) |> slice(1) |> ungroup()
  # Farbe abschnittsweise: jeder Abschnitt zwischen zwei Halten bekommt die Farbe der
  # Verspätung am Ende des Abschnitts. Holt ein Zug erst kurz vor dem Ziel 20 Minuten auf
  # sich, ist nur das letzte Stück orange.
  minuten <- function(ist, soll) as.numeric(difftime(ist, soll, units = "mins"))
  plan <- h |> group_by(trip_key) |> arrange(soll, .by_group = TRUE) |> ungroup()
  ist <- h |> filter(!is.na(ist)) |> group_by(trip_key) |> arrange(soll, .by_group = TRUE) |>
    filter(plausibel) |> ungroup() |> mutate(vk = kat_aus_minuten(minuten(ist, soll)))

  # Gefahrener Teil (bis jetzt) und erwarteter Rest; Übergang an der Position "jetzt"
  teile <- ist |> group_by(trip_key) |> group_modify(function(x, k) {
    vor <- x |> filter(ist <= jetzt)
    nach <- x |> filter(ist > jetzt)
    if (nrow(vor) && nrow(nach)) {
      a <- vor[nrow(vor), ]; b <- nach[1, ]
      w <- as.numeric(difftime(jetzt, a$ist, units = "secs")) / as.numeric(difftime(b$ist, a$ist, units = "secs"))
      p <- a; p$ist <- jetzt; p$y <- a$y + w * (b$y - a$y); p$hier <- TRUE
      p$soll <- a$soll + w * (b$soll - a$soll)
      p$vk <- kat_aus_minuten(minuten(p$ist, p$soll))
      vor <- bind_rows(mutate(vor, hier = FALSE), p)
      nach <- bind_rows(p, mutate(nach, hier = FALSE))
    } else {
      vor <- mutate(vor, hier = FALSE); nach <- mutate(nach, hier = FALSE)
    }
    bind_rows(mutate(vor, teil = "gefahren"), mutate(nach, teil = "erwartet"))
  }) |> ungroup()
  # Abschnitte: von Punkt i zu Punkt i+1, Farbe = Verspätung bei i+1
  # (Reihenfolge der Halte, nicht der Uhrzeit: sonst liefe die Linie bei Widersprüchen rückwärts)
  abschnitte <- teile |> group_by(trip_key, teil) |> arrange(soll, .by_group = TRUE) |>
    mutate(x0 = lag(ist), y0 = lag(y), s0 = lag(soll)) |>
    filter(!is.na(x0)) |> ungroup()
  gefahren <- abschnitte |> filter(teil == "gefahren")
  erwartet <- abschnitte |> filter(teil == "erwartet")
  position <- teile |> filter(hier, teil == "gefahren")

  # Verspätungsfläche: je Abschnitt ein Viereck zwischen Soll- und Ist-Linie
  flaeche <- abschnitte |> mutate(nr = row_number()) |>
    reframe(nr = rep(nr, each = 4), vk = rep(vk, each = 4),
            x = as.POSIXct(c(rbind(as.numeric(s0), as.numeric(soll), as.numeric(ist), as.numeric(x0))),
                           origin = "1970-01-01", tz = TZ),
            y = c(rbind(y0, y, y, y0)))
  # Markierungen. Kreis und Kreuz nur, wenn die DB den Teilausfall gemeldet hat, nicht schon,
  # wenn am Rand eine Zeit fehlt oder ein Zug planmäßig unterwegs endet.
  plan_enden <- plan |> group_by(trip_key) |> summarise(pa = first(pos), pe = last(pos), .groups = "drop")
  rand <- ist |> group_by(trip_key) |>
    summarise(status = first(status), k0 = first(vk), k1 = last(vk),
              x0 = first(ist), y0 = first(y), p0 = first(pos),
              x1 = last(ist), y1 = last(y), p1 = last(pos), .groups = "drop") |>
    left_join(plan_enden, by = "trip_key")
  start_regulaer <- rand |> filter(p0 == pa, status != "teilausfall_start", x0 <= jetzt)
  start_spaet <- rand |> filter(status == "teilausfall_start", x0 <= jetzt)
  ende_regulaer <- rand |> filter(p1 == pe, status != "teilausfall_ziel", x1 <= jetzt)
  ende_vorzeitig <- rand |> filter(status == "teilausfall_ziel")
  ausgefallen <- plan |> filter(status %in% c("ausgefallen", "ersatzverkehr"))

  xr <- range(c(h$soll, h$ist), na.rm = TRUE)
  if (!is.null(von)) xr[1] <- von
  if (!is.null(bis)) xr[2] <- bis
  g <- ggplot() +
    geom_hline(yintercept = st$y, colour = "#F0EEE7") +
    geom_polygon(data = flaeche, aes(x, y, group = nr, fill = vk), alpha = 0.22)
  if (jetzt > xr[1] && jetzt < xr[2])
    g <- g + geom_vline(xintercept = jetzt, colour = TINTE, linewidth = 0.4) +
      annotate("label", x = jetzt, y = min(st$y), label = paste("jetzt", format(jetzt, "%H:%M")),
               vjust = 1.4, size = 3.6, family = SCHRIFT, label.size = 0, fill = TINTE, colour = "#FFFFFF")
  g <- g +
    geom_path(data = plan, aes(soll, y, group = trip_key), colour = GRAU,
              linetype = "22", linewidth = 0.45, alpha = 0.7) +
    geom_path(data = ausgefallen, aes(soll, y, group = trip_key), colour = TINTE,
              linetype = "22", linewidth = 0.9) +
    geom_segment(data = erwartet, aes(x0, y0, xend = ist, yend = y, colour = vk), linewidth = 1.1,
                 linetype = "42", lineend = "butt") +
    geom_segment(data = gefahren, aes(x0, y0, xend = ist, yend = y, colour = vk), linewidth = 1.1,
                 lineend = "round") +
    geom_point(data = start_regulaer, aes(x0, y0, colour = k0), size = 1.8) +
    geom_point(data = ende_regulaer, aes(x1, y1, colour = k1), size = 1.8) +
    geom_point(data = start_spaet, aes(x0, y0), shape = 21, fill = GRUND,
               colour = FARBEN[["teil"]], size = 3, stroke = 1.3) +
    geom_point(data = ende_vorzeitig, aes(x1, y1), shape = 4,
               colour = FARBEN[["teil"]], size = 3.4, stroke = 1.6) +
    geom_point(data = position, aes(ist, y, fill = vk), shape = 21, colour = "#FFFFFF",
               size = 4, stroke = 1.2) +
    scale_colour_manual(values = FARBEN, breaks = names(KATEGORIEN)[1:5],
                        labels = KATEGORIEN[1:5], aesthetics = c("colour", "fill")) +
    scale_y_reverse(breaks = st$y, labels = st$name, expand = expansion(0.03)) +
    scale_x_datetime(date_labels = "%H:%M", date_breaks = "1 hour",
                     date_minor_breaks = "30 min", timezone = TZ) +
    coord_cartesian(xlim = xr, clip = "on") +
    labs(x = NULL, y = NULL) +
    thema() + theme(panel.grid.major.y = element_blank(),
                    panel.grid.major.x = element_line(colour = "#ECEAE3"),
                    panel.grid.minor.x = element_line(colour = "#F5F4EF"),
                    axis.text.x = element_text(size = 12),
                    axis.text.y = element_text(size = 12, colour = TINTE))
  if (legende) {
    g + labs(caption = paste0(
      "Farbe je Abschnitt = Verspätung am nächsten Halt · grau gestrichelt: Fahrplan · durchgezogen: gefahren · ",
      "gestrichelt dick: erwarteter Rest · Fläche: Verspätung\nPunkt = Beginn/Ende · großer Punkt = Zug ist gerade hier · Kreis = begann unterwegs · ",
      "Kreuz = endete vorzeitig · schwarz gestrichelt = ausgefallen"))
  } else {
    g + theme(legend.position = "none", plot.caption = element_blank())
  }
}

# Speichert den Bildfahrplan als zwei Bilder: Haltenamen (feste Spalte) und
# Grafik (scrollbar). Beide haben exakt dieselbe Höhe und Zeilenaufteilung.
bildfahrplan_bilder <- function(g, basis, breite = 22, hoehe = 5, dpi = 100) {
  gt <- ggplotGrob(g)
  achse <- unique(gt$layout$l[gt$layout$name == "axis-l"])
  links <- gt[, seq_len(achse)]
  rechts <- gt[, (achse + 1):ncol(gt)]
  ragg::agg_png(tempfile(fileext = ".png"), width = 400, height = 400, res = dpi)
  bl <- grid::convertWidth(sum(links$widths), "in", valueOnly = TRUE)
  grDevices::dev.off()
  bl <- bl + 0.08
  dateien <- paste0(basis, c("-halte.png", "-grafik.png"))
  ragg::agg_png(dateien[1], width = bl, height = hoehe, units = "in", res = dpi)
  grid::grid.draw(links); grDevices::dev.off()
  ragg::agg_png(dateien[2], width = breite, height = hoehe, units = "in", res = dpi)
  grid::grid.draw(rechts); grDevices::dev.off()
  list(halte = dateien[1], grafik = dateien[2], breite_halte = round(bl * dpi), breite_grafik = round(breite * dpi))
}

legende_bildfahrplan <- function() {
  sp <- function(farbe, text, stil = "linie") htmltools::span(class = paste("lg", stil),
    htmltools::span(class = "lg-zeichen", style = paste0("--c:", farbe)), text)
  htmltools::div(class = "bfp-legende",
    lapply(names(KATEGORIEN)[1:5], function(k) sp(FARBEN[[k]], KATEGORIEN[[k]])),
    htmltools::br(),
    sp(GRAU, "Fahrplan", "duenn"), sp(GRAU, "gefahren", "linie"), sp(GRAU, "erwarteter Rest", "strich"),
    sp(GRAU, "Zug ist gerade hier", "jetzt"), sp(FARBEN[["teil"]], "begann unterwegs", "kreis"),
    sp(FARBEN[["teil"]], "endete vorzeitig", "kreuz"), sp(TINTE, "ausgefallen", "duenn"))
}

# Zeit zum Sortieren: Soll-Abfahrt; fehlt sie (z. B. Bus statt Zug, nur Ankunft bekannt),
# der früheste Soll-Halt der Fahrt, sonst Soll-Ankunft minus übliche Fahrzeit.
sortierzeit <- function(d, f) {
  frueh <- d$halte |> filter(trip_key %in% f$trip_key, !is.na(soll)) |>
    group_by(trip_key) |> summarise(erster_halt = min(soll), .groups = "drop")
  fahrzeit <- stats::median(as.numeric(difftime(d$fahrten$soll_an, d$fahrten$soll_ab, units = "secs")), na.rm = TRUE)
  if (!is.finite(fahrzeit)) fahrzeit <- 45 * 60
  f |> left_join(frueh, by = "trip_key") |>
    mutate(sortierzeit = coalesce(soll_ab, erster_halt, soll_an - fahrzeit)) |>
    select(-erster_halt)
}

hhmm <- function(x) ifelse(is.na(x), "–", format(x, "%H:%M"))

# Ist-Zeit; "ca.", wenn die DB sie nie als erfolgt gemeldet hat (nur Prognose)
ist_text <- function(ist, quelle) paste0(ifelse(!is.na(ist) & !quelle %in% "REAL", "ca. ", ""), hhmm(ist))

# "Soll → Ist"; liegt die Zeit nach Mitternacht, steht das Kalenderdatum dahinter
soll_ist <- function(soll, ist, tag, quelle) {
  letzte <- as.Date(coalesce(ist, soll), tz = TZ)
  paste0(hhmm(soll), " → ", ist_text(ist, quelle),
         ifelse(!is.na(letzte) & letzte > tag, format(letzte, " (%d.%m.)"), ""))
}

tabelle_tag <- function(d, tag, jetzt = export_zeit(d)) {
  d$fahrten |> filter(datum == tag) |>
    sortierzeit(d, f = _) |>
    arrange(sortierzeit, zugnr) |>
    # Teilausfälle stehen oft schon vorher fest: dann dazuschreiben, ob der Zug schon fährt
    mutate(
      t_ab = if_else(status == "teilausfall_start", coalesce(start_ist, start_soll), coalesce(ist_ab, soll_ab)),
      t_an = if_else(status == "teilausfall_ziel", coalesce(ende_ist, ende_soll), coalesce(ist_an, soll_an)),
      offen = status %in% c("teilausfall_start", "teilausfall_ziel") & !is.na(t_an) & t_an > jetzt,
      zusatz = case_when(!offen ~ "",
                         !is.na(t_ab) & t_ab > jetzt ~ " · noch nicht abgefahren",
                         TRUE ~ " · unterwegs")) |>
    transmute(
      Zug = zugnr,
      Richtung = richtung_text,
      `Abfahrt Soll → Ist` = soll_ist(soll_ab, if_else(ab_ueberholt, as.POSIXct(NA, tz = TZ), ist_ab), tag, quelle_ab),
      `Ankunft Soll → Ist` = soll_ist(soll_an, ist_an, tag, quelle_an),
      `Verspätung` = ifelse(is.na(versp_an), "–", paste(versp_an, "Min")),
      Status = case_when(
        status == "angekommen" ~ "angekommen",
        status == "ausstehend" ~ "unterwegs",
        status == "geplant" ~ "noch nicht abgefahren",
        status == "ausgefallen" ~ "ausgefallen",
        status == "ersatzverkehr" ~ "Bus statt Zug",
        status == "teilausfall_ziel" & offen ~ paste0("endet in ", endete_in,
                                             ifelse(is.na(versp_ende), "", paste0(" (+", versp_ende, ")"))),
        status == "teilausfall_ziel" ~ paste0("endete in ", endete_in,
                                             ifelse(is.na(versp_ende), "", paste0(" (+", versp_ende, ")"))),
        status == "teilausfall_start" & offen ~ paste0("beginnt erst in ", startete_in),
        status == "teilausfall_start" ~ paste0("begann erst in ", startete_in),
        TRUE ~ status),
      Status = paste0(Status, zusatz),
      kat = as.character(kat)
    )
}

# 8 Ergebnis aller Fahrten -------------------------------------------------
grafik_ergebnis <- function(f) {
  k <- as.data.frame(table(kat = factor(auswertbar(f)$kat, levels = names(KATEGORIEN))))
  k$kat <- factor(k$kat, levels = rev(names(KATEGORIEN)))
  ggplot(k, aes(Freq, "a", fill = kat)) +
    geom_col(width = 0.6) +
    scale_fill_manual(values = FARBEN, labels = KATEGORIEN, breaks = names(KATEGORIEN)) +
    scale_x_continuous(expand = expansion(0)) +
    guides(fill = guide_legend(nrow = 2)) +
    theme_void(base_family = SCHRIFT) +
    theme(legend.position = "top", legend.title = element_blank(),
          legend.text = element_text(size = 11, colour = TINTE),
          legend.box.spacing = unit(14, "pt"),
          plot.margin = margin(18, 20, 10, 20),
          plot.background = element_rect(fill = GRUND, colour = NA))
}

# 9 Gründe -------------------------------------------------------------------
grafik_gruende <- function(d, top = 8) {
  f <- auswertbar(d$fahrten) |> filter(kat != "puenktlich")
  g <- d$gruende |> filter(art == "grund", trip_key %in% f$trip_key) |>
    distinct(trip_key, code, text) |>
    count(code, text, name = "n") |>
    mutate(p = n / nrow(f), label = paste0("[", code, "] ", text)) |>
    arrange(desc(n)) |> slice_head(n = top) |>
    mutate(bereich = unname(ZUSTAENDIG[code]), bereich = ifelse(is.na(bereich), "extern", bereich))
  ohne <- 1 - n_distinct(d$gruende$trip_key[d$gruende$art == "grund" & d$gruende$trip_key %in% f$trip_key]) / nrow(f)
  g <- bind_rows(g, data.frame(label = "ohne Angabe", p = ohne, bereich = "ohne"))
  ggplot(g, aes(p, factor(label, levels = rev(label)), fill = bereich)) +
    geom_col(width = 0.65) +
    geom_text(aes(label = prozent(p)), hjust = -0.15, family = SCHRIFT, size = 3.6) +
    scale_fill_manual(values = c(infra = "#1F5FA8", betrieb = "#8FB3DC", evu = "#E3782A",
                                 extern = "#9C9A93", ohne = "#D5D3CB"),
                      breaks = intersect(c("infra", "betrieb", "evu", "extern"), g$bereich),
                      labels = function(b) unname(ZUSTAENDIG_TEXT[b])) +
    scale_x_continuous(labels = percent_format(), expand = expansion(c(0, 0.12))) +
    guides(fill = guide_legend(ncol = 1)) +
    labs(x = NULL, y = NULL, subtitle = "Anteil der Fahrten mit Problemen, bei denen die DB diesen Grund nannte") +
    thema() + theme(panel.grid.major.y = element_blank(),
                    legend.background = element_rect(fill = "#FFFFFF", colour = NA),
                    legend.margin = margin(6, 8, 6, 8)) +
    legende_innen(c(0.99, 0.02))
}

anteile_zustaendig <- function(d) {
  f <- auswertbar(d$fahrten) |> filter(kat != "puenktlich")
  d$gruende |> filter(art == "grund", trip_key %in% f$trip_key, !is.na(bereich)) |>
    distinct(trip_key, bereich) |>
    count(bereich) |> mutate(p = n / sum(n), text = unname(ZUSTAENDIG_TEXT[bereich])) |>
    arrange(desc(p))
}

grafik_zustaendig <- function(d) {
  a <- anteile_zustaendig(d)
  a$bereich <- factor(a$bereich, levels = rev(a$bereich))
  ggplot(a, aes(p, "a", fill = bereich)) +
    geom_col(width = 0.6) +
    geom_text(aes(label = ifelse(p >= 0.08, prozent(p), "")), position = position_stack(vjust = 0.5), family = SCHRIFT,
              size = 4.2, fontface = "bold", colour = "#FFFFFF") +
    scale_fill_manual(values = c(infra = "#1F5FA8", betrieb = "#5E8BC0", evu = "#C55A1E",
                                 extern = "#6F6D66"), labels = ZUSTAENDIG_TEXT,
                      breaks = names(ZUSTAENDIG_TEXT)) +
    guides(fill = guide_legend(nrow = 2)) +
    theme_void(base_family = SCHRIFT) +
    theme(legend.position = "bottom", legend.title = element_blank(),
          legend.text = element_text(size = 11, colour = TINTE),
          legend.box.spacing = unit(12, "pt"),
          plot.margin = margin(10, 0, 18, 0),
          plot.background = element_rect(fill = GRUND, colour = NA))
}

# 10 Vorzeitige Enden --------------------------------------------------------
grafik_enden <- function(f, richtung = NULL) {
  e <- auswertbar(f)
  if (!is.null(richtung)) e <- e |> filter(.data$richtung == !!richtung)
  e <- e |>
    mutate(ort = case_when(
      status == "teilausfall_ziel" ~ paste("endete in", coalesce(endete_in, "unbekanntem Ort")),
      status == "teilausfall_start" ~ paste("begann in", coalesce(startete_in, "unbekanntem Ort")))) |>
    filter(!is.na(ort)) |> count(ort, sort = TRUE)
  titel <- if (!is.null(richtung)) unname(RICHTUNG[richtung]) else NULL
  if (!nrow(e)) {
    return(ggplot() + annotate("text", x = 0, y = 0, label = "keine Teilausfälle", family = SCHRIFT,
                               size = 4.2, colour = GRAU) +
             labs(subtitle = titel) + theme_void(base_family = SCHRIFT) +
             theme(plot.subtitle = element_text(face = "bold", size = 13, colour = TINTE),
                   plot.margin = margin(10, 14, 10, 14)))
  }
  ggplot(e, aes(n, factor(ort, levels = rev(ort)))) +
    geom_col(fill = FARBEN[["teil"]], width = 0.6) +
    geom_text(aes(label = n), hjust = -0.3, family = SCHRIFT, size = 3.8) +
    scale_x_continuous(expand = expansion(c(0, 0.15))) +
    labs(x = NULL, y = NULL, subtitle = titel) +
    thema() + theme(panel.grid.major.y = element_blank(), axis.text.x = element_blank(),
                    panel.grid = element_blank(),
                    plot.subtitle = element_text(face = "bold", size = 13, colour = TINTE))
}

# 11 Wochenbilanz für Social Media (1080 × 1080) ----------------------------
social_karte <- function(f, datei, woche_ende = max(f$datum[f$abgeschlossen]), url = "") {
  woche_start <- woche_ende - 6
  w <- f |> filter(datum >= woche_start, datum <= woche_ende)
  k <- kennzahlen(w)
  kw <- isoweek(woche_ende)
  n100 <- auf_100(c(k$puenktlich, sum(k$pro_kategorie[c("leicht", "deutlich", "stark")]), k$teil, k$ausfall))
  farben <- c("#2E6DB4", "#E3782A", "#7A4FB5", "#6F7380")
  pts <- data.frame(i = 0:99, col = rep(farben, n100))
  pts$x <- 0.07 + (pts$i %% 20) * 0.0455
  pts$y <- 0.42 - (pts$i %/% 20) * 0.047
  g <- ggplot() +
    annotate("rect", xmin = 0, xmax = 1, ymin = 0, ymax = 1, fill = TINTE) +
    annotate("label", x = 0.07, y = 0.92, label = LINIE$linie, hjust = 0, family = SCHRIFT,
             fontface = "bold", size = 11, fill = "#F3C14B", colour = TINTE, label.size = 0,
             label.padding = unit(8, "pt")) +
    annotate("text", x = 0.23, y = 0.92, label = paste(LINIE$a, "↔", sub(" Hbf$", "", LINIE$b)), hjust = 0, family = SCHRIFT,
             size = 9, colour = "#C9CBD1") +
    annotate("text", x = 0.93, y = 0.92, hjust = 1, family = SCHRIFT, size = 8.5, colour = "#C9CBD1",
             label = paste0("KW ", kw, " · ", format(woche_start, "%d.%m."), "–", format(woche_ende, "%d.%m."))) +
    annotate("text", x = 0.07, y = 0.71, hjust = 0, family = SCHRIFT, fontface = "bold", size = 68,
             colour = "#F3C14B", label = prozent(k$anteil_fahrgast)) +
    annotate("text", x = 0.07, y = 0.565, hjust = 0, family = SCHRIFT, fontface = "bold", size = 17,
             colour = "#F5F4EF", label = "der Züge kamen pünktlich an.") +
    geom_point(data = pts, aes(x, y), colour = pts$col, size = 11) +
    annotate("text", x = c(0.07, 0.39, 0.70), y = 0.135, hjust = 0, family = SCHRIFT,
             fontface = "bold", size = 18, colour = "#F5F4EF",
             label = c(zahl(k$ausfall), zahl(k$teil_ziel), paste(zahl(k$versp_max), "Min"))) +
    annotate("text", x = c(0.07, 0.39, 0.70), y = 0.075, hjust = 0, family = SCHRIFT, size = 7.5,
             colour = "#C9CBD1", label = c("fielen aus oder Bus", "endeten vorzeitig", "größte Verspätung")) +
    annotate("text", x = 0.07, y = 0.025, hjust = 0, family = SCHRIFT, size = 6, colour = "#9C9EA6",
             label = paste0("Pünktlich = unter 4 Min. Ausfälle zählen mit. ", url)) +
    scale_x_continuous(limits = c(0, 1), expand = c(0, 0)) +
    scale_y_continuous(limits = c(0, 1), expand = c(0, 0)) +
    coord_fixed() + theme_void()
  ragg::agg_png(datei, width = 1080, height = 1080, units = "px", res = 72)
  print(g)
  invisible(grDevices::dev.off())
  datei
}
