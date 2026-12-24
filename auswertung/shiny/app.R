# Niederrhein-Bahnmonitor – Nachweis-Explorer (intern)
# Start: shiny::runApp("shiny")  oder auf RStudio Server / Shiny Server
# Umgebungsvariablen:
#   BM_DATEN   Basis der Datenverzeichnisse (je Linie <id>.sqlite, raw/, export/)
#              Standard ~/bahnmonitor-daten; ohne Daten werden die Testdaten gezeigt

library(shiny)
library(bslib)
library(DT)
library(DBI)

invisible(suppressWarnings(Sys.setlocale("LC_ALL", "C.UTF-8")))
wurzel <- normalizePath(file.path(getwd(), ".."), mustWork = FALSE)
if (!file.exists(file.path(wurzel, "R", "laden.R"))) wurzel <- normalizePath(".")
source(file.path(wurzel, "R", "laden.R"), encoding = "UTF-8")
source(file.path(wurzel, "R", "grafiken.R"), encoding = "UTF-8")

BASIS <- path.expand(Sys.getenv("BM_DATEN", "~/bahnmonitor-daten"))
LINIEN_IDS <- sub("\\.json$", "", list.files(file.path(wurzel, "..", "tracker", "linien"), "\\.json$"))
if (!length(LINIEN_IDS)) LINIEN_IDS <- "rb31"
LINIEN_WAHL <- setNames(LINIEN_IDS, toupper(LINIEN_IDS))

pfade <- function(id) {
  data <- file.path(BASIS, id)
  export <- file.path(data, "export")
  if (!file.exists(file.path(export, "fahrten.csv"))) export <- file.path(wurzel, "testdaten", id)
  list(data = data, export = export, db = file.path(data, paste0(id, ".sqlite")))
}

STATUS_TEXT <- c(angekommen = "angekommen", ausgefallen = "ausgefallen", ersatzverkehr = "Bus statt Zug",
                 teilausfall_ziel = "endete vorzeitig", teilausfall_start = "begann später",
                 ausstehend = "unterwegs", geplant = "noch nicht abgefahren", unvollstaendig = "unvollständig")

lade <- function(p) bm_laden(p$export)

manifest <- function(p) {
  m <- file.path(p$data, "raw", "MANIFEST.sha256")
  if (!file.exists(m)) return(data.frame(sha = character(), datei = character(), zeit = character()))
  x <- read.table(m, col.names = c("sha", "datei", "zeit"), colClasses = "character")
  x
}

ui <- page_sidebar(
  title = "Niederrhein-Bahnmonitor · Nachweis-Explorer", fillable = FALSE,
  theme = bs_theme(version = 5, bg = "#F5F4EF", fg = "#16181D", primary = "#16181D",
                   base_font = font_collection("Inter", "system-ui", "sans-serif")),
  sidebar = sidebar(
    width = 290,
    selectInput("linie", "Linie", LINIEN_WAHL),
    dateRangeInput("zeitraum", "Zeitraum", language = "de", format = "dd.mm.yyyy", separator = "bis",
                   start = Sys.Date() - 30, end = Sys.Date()),
    selectInput("richtung", "Richtung", c("beide" = "", "hin" = "hin", "zurück" = "rueck")),
    selectInput("status", "Status",
                c("alle" = "alle", "nur Probleme" = "probleme", "ausgefallen oder Bus" = "ausfall",
                  "Teilausfall" = "teil", "ab 4 Min verspätet" = "spaet", "ab 30 Min verspätet" = "stark")),
    sliderInput("stunden", "Abfahrt zwischen", min = 3, max = 27, value = c(3, 27), step = 1, post = " Uhr"),
    # intern laufen die Stunden bis 27 (Betriebstag), angezeigt wird die Uhrzeit: 24 -> 0, 27 -> 3
    tags$script(HTML("$(document).on('shiny:sessioninitialized', function() {
      var s = $('#stunden').data('ionRangeSlider');
      if (s) s.update({ prettify: function(n) { return n % 24; } });
    });")),
    helpText("Von 3 Uhr bis 3 Uhr am nächsten Morgen (ein Betriebstag)"),
    checkboxInput("werktag", "nur Montag bis Freitag", FALSE),
    downloadButton("csv", "CSV exportieren", class = "btn-warning"),
    actionButton("neu", "Daten neu laden", class = "btn-outline-dark"),
    helpText(textOutput("quelle"))
  ),
  layout_columns(
    fill = FALSE,
    value_box("Fahrten", textOutput("k_n")),
    value_box("pünktlich (Fahrgastsicht)", textOutput("k_p")),
    value_box("Ausfall + Teilausfall", textOutput("k_a")),
    value_box("Abrufe ohne Fehler", textOutput("k_ok"))
  ),
  layout_columns(
    col_widths = c(7, 5), height = "640px",
    card(card_header("Fahrten – Zeile anklicken für den Nachweis"), DTOutput("tab"), full_screen = TRUE),
    card(card_header(textOutput("titel")),
         uiOutput("detail"),
         full_screen = TRUE)
  ),
  card(card_header("Bildfahrplan des gewählten Tages"), plotOutput("marey", height = 460),
       full_screen = TRUE, fill = FALSE, min_height = 520)
)

server <- function(input, output, session) {
  # nicht "p" nennen: das würde shiny::p() verdecken
  ordner <- reactive(pfade(input$linie))
  start <- lade(pfade(LINIEN_IDS[1])); start$linie_id <- LINIEN_IDS[1]
  daten <- reactiveVal(start)
  observeEvent(list(input$linie, input$neu), {
    neu <- !identical(isolate(daten())$linie_id, input$linie) || is.null(input$neu) || input$neu == 0
    d <- lade(ordner()); d$linie_id <- input$linie
    daten(d)
    updateSelectInput(session, "richtung", choices = c("beide" = "", setNames(names(RICHTUNG), RICHTUNG)),
                      selected = isolate(input$richtung))
    if (neu) updateDateRangeInput(session, "zeitraum", start = max(d$fahrten$datum) - 30, end = max(d$fahrten$datum))
  })

  output$quelle <- renderText(paste0("Export: ", ordner()$export, if (daten()$testdaten) " (TESTDATEN)" else "",
                                     " · Stand ", daten()$meta$erzeugt))

  gefiltert <- reactive({
    f <- daten()$fahrten
    z <- input$zeitraum
    f <- f |> filter(datum >= z[1], datum <= z[2],
                     is.na(stunde) | (stunde >= input$stunden[1] & stunde < input$stunden[2]))
    if (nzchar(input$richtung)) f <- f |> filter(richtung == input$richtung)
    if (input$werktag) f <- f |> filter(werktag)
    f <- switch(input$status,
      probleme = f |> filter(kat != "puenktlich"),
      ausfall = f |> filter(kat == "ausfall"),
      teil = f |> filter(kat == "teil"),
      spaet = f |> filter(versp_an >= SCHWELLE_NRW),
      stark = f |> filter(versp_an >= 30),
      f)
    f |> sortierzeit(daten(), f = _) |> arrange(sortierzeit, zugnr) |> select(-sortierzeit)
  })

  output$k_n <- renderText(zahl(nrow(auswertbar(gefiltert()))))
  output$k_p <- renderText({ k <- kennzahlen(gefiltert()); if (k$n) prozent(k$anteil_fahrgast) else "–" })
  output$k_a <- renderText({ k <- kennzahlen(gefiltert()); if (k$n) prozent((k$ausfall + k$teil) / k$n) else "–" })
  output$k_ok <- renderText({
    m <- daten()$meta
    if (is.null(m$abrufe) || !m$abrufe) "–" else prozent(1 - m$abrufe_fehler / m$abrufe, 1)
  })

  tabelle <- reactive({
    gefiltert() |> transmute(
      Betriebstag = format(datum, "%d.%m."), Zug = zugnr,
      Richtung = ifelse(richtung == "hin", paste("→", LINIE$b), paste("→", LINIE$a)),
      `Soll ab` = hhmm(soll_ab),
      `Ist an` = ist_text(ist_an, quelle_an),
      `Versp.` = versp_an,
      Status = unname(STATUS_TEXT[status]),
      Ort = coalesce(endete_in, startete_in, ""))
  })

  output$tab <- renderDT(datatable(
    tabelle(), selection = "single", rownames = FALSE,
    options = list(pageLength = 15, dom = "tip", language = list(
      info = "_START_–_END_ von _TOTAL_", paginate = list(previous = "zurück", `next` = "weiter"),
      emptyTable = "Keine Fahrten im Filter"))
  ) |> formatStyle("Status", backgroundColor = styleEqual(
    c("ausgefallen", "Bus statt Zug", "endete vorzeitig", "begann später"),
    c("#E2E1DC", "#E2E1DC", "#EBE2F5", "#EBE2F5"))))

  gewaehlt <- reactive({
    i <- input$tab_rows_selected
    if (length(i)) gefiltert()[i, ] else NULL
  })

  output$titel <- renderText({
    g <- gewaehlt()
    if (is.null(g)) "Nachweis" else paste0(LINIE$linie, " (", g$zugnr, ") · ", format(g$datum, "%d.%m.%Y"), " · ", g$richtung_text)
  })

  verlauf <- reactive({
    g <- gewaehlt()
    if (is.null(g) || !file.exists(ordner()$db)) return(NULL)
    con <- dbConnect(RSQLite::SQLite(), ordner()$db, flags = RSQLite::SQLITE_RO)
    on.exit(dbDisconnect(con))
    dbGetQuery(con, "SELECT h.ts, h.station, h.kind, h.actual, h.time_type, h.cancelled,
                            h.destination_cancelled, h.raw_file, e.planned
                     FROM history h LEFT JOIN events e
                       ON e.trip_key = h.trip_key AND e.station = h.station AND e.kind = h.kind
                     WHERE h.trip_key = ? ORDER BY h.ts", params = list(g$trip_key))
  })

  output$detail <- renderUI({
    g <- gewaehlt()
    if (is.null(g)) return(p("Wähle links eine Fahrt aus."))
    d <- daten()
    halte <- d$halte |> filter(trip_key == g$trip_key) |> arrange(soll) |>
      transmute(Halt = coalesce(name, eva), Art = art, Soll = format(soll, "%H:%M"),
                Ist = ifelse(ausfall, "fällt aus", ifelse(is.na(ist), "–", format(ist, "%H:%M"))),
                `+Min` = ifelse(is.na(ist), NA_character_,
                               sprintf("%+d", as.integer(round(as.numeric(difftime(ist, soll, units = "mins")))))),
                Quelle = paste0(coalesce(zeitart, ""), ifelse(plausibel %in% FALSE, " (widersprüchlich)", "")))
    gr <- d$gruende |> filter(trip_key == g$trip_key) |> pull(text) |> unique()
    v <- verlauf()
    man <- manifest(ordner())
    tagList(
      tags$h6("Halte"),
      renderTable(halte, striped = TRUE, spacing = "xs", na = "–"),
      if (length(gr)) tagList(tags$h6("Gemeldete Gründe"), tags$ul(lapply(gr, tags$li))),
      tags$h6("Verlauf der Meldungen"),
      if (is.null(v) || !nrow(v)) p(class = "text-muted", "Kein Prüfpfad verfügbar (Datenbank nicht gefunden).")
      else tags$ul(class = "list-unstyled small", lapply(seq_len(nrow(v)), function(i) {
        r <- v[i, ]
        sha <- man$sha[match(r$raw_file, man$datei)]
        tags$li(tags$strong(substr(r$ts, 12, 16)), " · ", r$station, " ", r$kind, ": ",
                if (r$cancelled == 1) "Halt fällt aus" else paste0(substr(r$actual, 12, 16), " (", r$time_type, ")"),
                if (!is.na(r$raw_file)) tags$div(class = "text-muted", style = "font-family:monospace;font-size:11px",
                                                 r$raw_file, if (!is.na(sha)) paste0(" · SHA-256 ", substr(sha, 1, 12), "…")))
      })),
      if (!is.null(v) && nrow(v) && any(!is.na(v$raw_file)))
        selectInput("rohdatei", "Rohdatei", choices = unique(na.omit(v$raw_file))),
      if (!is.null(v) && nrow(v) && any(!is.na(v$raw_file)))
        downloadButton("roh", "Rohdatei herunterladen", class = "btn-outline-dark btn-sm")
    )
  })

  output$roh <- downloadHandler(
    filename = function() basename(input$rohdatei),
    content = function(file) {
      pfad <- normalizePath(file.path(ordner()$data, input$rohdatei), mustWork = TRUE)
      stopifnot(startsWith(pfad, normalizePath(file.path(ordner()$data, "raw"))))
      file.copy(pfad, file)
    })

  output$marey <- renderPlot({
    g <- gewaehlt()
    tag <- if (is.null(g)) max(gefiltert()$datum, na.rm = TRUE) else g$datum
    if (!is.finite(tag)) return(NULL)
    grafik_bildfahrplan(daten(), tag)
  }, res = 96)

  output$csv <- downloadHandler(
    filename = function() paste0(input$linie, "_", format(input$zeitraum[1]), "_", format(input$zeitraum[2]), ".csv"),
    content = function(file) {
      x <- gefiltert() |> select(trip_key, datum, richtung, zugnr, soll_ab, ist_ab, versp_ab, quelle_ab, soll_an, ist_an,
                                 versp_an, quelle_an, status, endete_in, versp_ende, startete_in, versp_start)
      readr::write_csv2(x, file)
    })
}

shinyApp(ui, server)
