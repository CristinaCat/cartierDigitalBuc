# ==============================================================================
# SCRIPT: run_api.R
# ROL: Pornește API-ul Plumber local. Parola se cere la rulare, nu stă în cod.
# Oprire: butonul Stop din consola RStudio (sau Esc)
# ==============================================================================

pachete <- c("plumber", "DBI", "RPostgres", "jsonlite", "rstudioapi")
lipsa <- setdiff(pachete, rownames(installed.packages()))
if (length(lipsa)) install.packages(lipsa)

if (!nzchar(Sys.getenv("PGPASSWORD"))) {
  Sys.setenv(PGPASSWORD = rstudioapi::askForPassword("Parola utilizator seminar"))
}

# plumber.R se caută lângă acest script, oricare ar fi folderul de lucru:
# merge cu source("run_api.R"), source("api/run_api.R") sau source("dashboard_urban/api/run_api.R")
dosar_script <- tryCatch(dirname(sys.frame(1)$ofile), error = function(e) NULL)
candidati <- c(if (!is.null(dosar_script)) file.path(dosar_script, "plumber.R"),
               "plumber.R", "api/plumber.R", "dashboard_urban/api/plumber.R")
fisier_api <- candidati[file.exists(candidati)][1]
if (is.na(fisier_api)) stop("Nu găsesc plumber.R. Rulează source() pe run_api.R din folderul lui.")
message("Pornesc API-ul din: ", normalizePath(fisier_api))

api <- plumber::pr(fisier_api)
plumber::pr_run(api, host = "127.0.0.1", port = 8000, docs = TRUE)
# Documentația interactivă (Swagger): http://127.0.0.1:8000/__docs__/
