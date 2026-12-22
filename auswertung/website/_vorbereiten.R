# Läuft vor dem Rendern: Downloads und Wochenbilanz-Bild bereitstellen
source("_setup.R")
unlink(c("downloads", "bilder"), recursive = TRUE)   # nichts von einer anderen Linie übernehmen
dir.create("downloads", showWarnings = FALSE)
for (datei in c("fahrten.csv", "halte.csv", "gruende.csv", "strecke.csv", "meta.json"))
  file.copy(file.path(EXPORT, datei), file.path("downloads", datei), overwrite = TRUE)
manifest <- Sys.getenv("BM_MANIFEST", file.path(dirname(EXPORT), "raw", "MANIFEST.sha256"))
if (file.exists(manifest)) file.copy(manifest, "downloads/MANIFEST.sha256", overwrite = TRUE)
social_karte(f, "downloads/wochenbilanz.png", url = Sys.getenv("BM_URL", ""))
