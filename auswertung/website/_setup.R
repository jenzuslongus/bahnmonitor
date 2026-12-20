# Gemeinsames Setup für alle Seiten
invisible(suppressWarnings(Sys.setlocale("LC_ALL", "C.UTF-8")))
ordner <- normalizePath(file.path(getwd(), ".."))
source(file.path(ordner, "R", "laden.R"), encoding = "UTF-8")
source(file.path(ordner, "R", "grafiken.R"), encoding = "UTF-8")
EXPORT <- Sys.getenv("RB31_EXPORT", file.path(ordner, "testdaten", "daten"))
ZIEL <- suppressWarnings(as.numeric(Sys.getenv("RB31_ZIELWERT", NA)))  # z. B. 0.9
d <- rb31_laden(EXPORT)
f <- d$fahrten
f_fertig <- auswertbar(f)
if (!nrow(f_fertig)) stop("Noch keine abgeschlossenen Fahrten im Export – die Website wird erst gebaut, wenn Daten da sind.")
letzter_tag <- max(f_fertig$datum)
f30 <- f |> filter(datum > letzter_tag - 30, datum <= letzter_tag)
k30 <- kennzahlen(f30)
zeitraum30 <- paste0(format(letzter_tag - 29, "%d.%m."), "–", format(letzter_tag, "%d.%m.%Y"))
stand <- format(with_tz(ymd_hms(d$meta$erzeugt, quiet = TRUE), TZ), "%d.%m.%Y, %H:%M Uhr")

hinweis_testdaten <- function() {
  if (d$testdaten) htmltools::div(class = "testdaten",
    "Achtung: Diese Seite zeigt erfundene Testdaten. Die echten Zahlen erscheinen, sobald der Tracker genug Daten gesammelt hat.")
}

balken <- function(text, wert, farbe) {
  htmltools::div(class = "balken",
    htmltools::div(class = "balken-kopf", htmltools::span(text), htmltools::strong(prozent(wert))),
    htmltools::div(class = "balken-spur",
      htmltools::div(style = sprintf("width:%.1f%%;background:%s", 100 * wert, farbe))))
}

kachel <- function(titel, wert, unter) {
  htmltools::div(class = "kachel",
    htmltools::div(class = "kachel-titel", titel),
    htmltools::div(class = "kachel-wert", wert),
    htmltools::div(class = "kachel-unter", unter))
}

legende <- function(f) {
  n <- table(factor(auswertbar(f)$kat, levels = names(KATEGORIEN)))
  p <- auf_100(as.numeric(n))
  htmltools::tags$ul(class = "legende", lapply(seq_along(KATEGORIEN), function(i)
    htmltools::tags$li(htmltools::span(class = "punkt", style = paste0("background:", FARBEN[[i]])),
                       htmltools::span(KATEGORIEN[[i]]), htmltools::strong(p[i]))))
}

tabelle_html <- function(df, klasse = "tab") {
  knitr::kable(df, format = "html", escape = TRUE, table.attr = paste0('class="', klasse, '"'))
}
