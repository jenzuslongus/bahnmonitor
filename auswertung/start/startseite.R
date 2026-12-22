# Startseite des Niederrhein-Bahnmonitors: eine Karte je Linie mit den Kernzahlen
# der letzten 30 Tage. Aufruf (macht bauen.sh):
#   Rscript startseite.R <ziel/index.html> rb31 re10 ...
# Liest je Linie den Export aus $BM_DATEN/<linie>/export (oder $BM_EXPORT_<LINIE>).
# Später kann hier auch die Vergleichsseite entstehen: alle Linien sind schon geladen.
invisible(suppressWarnings(Sys.setlocale("LC_ALL", "C.UTF-8")))
args <- commandArgs(trailingOnly = TRUE)
ziel <- args[1]
linien <- args[-1]
hier <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(), value = TRUE))))
source(file.path(hier, "..", "R", "laden.R"), encoding = "UTF-8")
library(htmltools)

daten_basis <- Sys.getenv("BM_DATEN", path.expand("~/bahnmonitor-daten"))
LINIE_START <- LINIE
RICHTUNG_START <- RICHTUNG

karte <- function(id) {
  cfg <- jsonlite::read_json(file.path(hier, "..", "..", "tracker", "linien", paste0(id, ".json")))
  export <- Sys.getenv(paste0("BM_EXPORT_", toupper(id)), file.path(daten_basis, id, "export"))
  LINIE <<- LINIE_START; RICHTUNG <<- RICHTUNG_START
  k <- NULL; zeitraum <- NULL; testdaten <- FALSE
  if (file.exists(file.path(export, "fahrten.csv"))) {
    d <- tryCatch(bm_laden(export), error = function(e) NULL)
    if (!is.null(d)) {
      fertig <- auswertbar(d$fahrten)
      if (nrow(fertig)) {
        letzter <- max(fertig$datum)
        k <- kennzahlen(d$fahrten |> filter(datum > letzter - 30, datum <= letzter))
        zeitraum <- paste0(format(letzter - 29, "%d.%m."), "–", format(letzter, "%d.%m.%Y"))
        testdaten <- isTRUE(d$testdaten)
      }
    }
  }
  kopf <- div(class = "kopf",
    span(class = "linie", cfg$linie),
    div(div(class = "strecke", paste(cfg$a$name, "↔", cfg$b$name)),
        div(class = "beiname", paste(c(cfg$beiname, cfg$betreiber), collapse = " · "))))
  if (is.null(k)) {
    inhalt <- p(class = "leer", "Sammelt noch Daten. Die Zahlen erscheinen, sobald die ersten Fahrten abgeschlossen sind.")
  } else {
    inhalt <- tagList(
      div(class = "eyebrow", paste("letzte 30 Tage ·", zeitraum), if (testdaten) span(class = "test", "Testdaten")),
      div(class = "gross", prozent(k$anteil_fahrgast)),
      p(class = "unter", "der geplanten Züge kamen pünktlich an (unter 4 Min., Ausfälle zählen mit)."),
      div(class = "zahlen",
        div(strong(zahl(k$ausfall)), span("ausgefallen oder Bus")),
        div(strong(zahl(k$teil)), span("nur Teilstrecke")),
        div(strong(if (is.na(k$versp_max)) "–" else paste(k$versp_max, "Min")), span("größte Verspätung"))))
  }
  a(class = "karte", href = paste0(id, "/index.html"), kopf, inhalt,
    span(class = "weiter", paste(cfg$linie, "ansehen →")))
}

css <- "
:root{--tinte:#16181D;--grau:#5A5F6B;--linie:#DAD8D0;--grund:#F5F4EF;--gelb:#F3C14B}
*{box-sizing:border-box}
body{margin:0;background:var(--grund);color:var(--tinte);font-family:Inter,'Segoe UI',system-ui,-apple-system,Roboto,sans-serif;font-size:17px}
header{background:var(--tinte);color:var(--grund);padding:14px 24px;font-weight:700;font-size:20px}
main{max-width:1180px;margin:0 auto;padding:24px}
h1{font-family:'Space Grotesk',Inter,system-ui,sans-serif;font-size:clamp(32px,5vw,52px);line-height:1.08;margin:18px 0 12px;letter-spacing:-.01em}
.einleitung{font-size:19px;line-height:1.5;color:#3A3E47;max-width:680px}
.karten{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:20px;margin:32px 0}
.karte{display:block;background:#fff;border:1px solid var(--linie);border-radius:14px;padding:22px 24px;color:inherit;text-decoration:none}
.karte:hover{border-color:var(--tinte)}
.kopf{display:flex;gap:14px;align-items:center}
.linie{background:var(--gelb);font-weight:800;font-size:22px;padding:6px 12px;border-radius:8px}
.strecke{font-weight:700;font-size:19px}.beiname{color:var(--grau);font-size:14px}
.eyebrow{font-size:13px;font-weight:600;letter-spacing:.04em;text-transform:uppercase;color:var(--grau);margin-top:22px}
.test{background:#F8D9CF;color:#7A2412;border-radius:6px;padding:2px 8px;margin-left:8px;text-transform:none;letter-spacing:0}
.gross{font-family:'Space Grotesk',Inter,system-ui,sans-serif;font-size:64px;font-weight:800;line-height:1;margin:6px 0}
.unter{margin:4px 0 18px;color:#3A3E47}
.zahlen{display:flex;gap:28px;flex-wrap:wrap}.zahlen div{display:flex;flex-direction:column}
.zahlen strong{font-size:24px}.zahlen span{font-size:13px;color:var(--grau)}
.leer{color:var(--grau);margin:22px 0}
.weiter{display:inline-block;margin-top:20px;font-weight:600}
footer{max-width:1180px;margin:0 auto;padding:24px;font-size:14px;color:var(--grau)}
footer a{color:inherit}
"

# <head> von Hand: htmltools würde tags$head beim Ausgeben weglassen
kopf <- paste0('<head>\n<meta charset="utf-8">\n',
               '<meta name="viewport" content="width=device-width, initial-scale=1">\n',
               '<title>Niederrhein-Bahnmonitor</title>\n<style>', css, '</style>\n</head>')
koerper <- tags$body(
    tags$header("Niederrhein-Bahnmonitor"),
    tags$main(
      h1("Wie pünktlich sind die Züge am Niederrhein?"),
      p(class = "einleitung",
        "Ein unabhängiges Fahrgastprojekt zählt jede Fahrt mit: Verspätungen, Ausfälle und Züge, die nicht die ganze Strecke fahren. Grundlage sind die Echtzeitdaten der DB InfraGO."),
      div(class = "karten", lapply(linien, karte))),
    tags$footer(
      "Niederrhein-Bahnmonitor · unabhängiges Fahrgastprojekt · kein Angebot der DB, des VRR oder der Verkehrsunternehmen · ",
      a(href = paste0(linien[1], "/impressum.html"), "Impressum"), " · ",
      a(href = paste0(linien[1], "/datenschutz.html"), "Datenschutz")))

dir.create(dirname(ziel), showWarnings = FALSE, recursive = TRUE)
html <- c("<!DOCTYPE html>", '<html lang="de">', kopf, as.character(koerper), "</html>")
writeLines(enc2utf8(html), ziel, useBytes = TRUE)
cat("Startseite:", ziel, "\n")
