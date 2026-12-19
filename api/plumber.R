# ==============================================================================
# SCRIPT: plumber.R
# ROL: API REST peste baza PostGIS seminar07112026 (Cartier Digital)
#      R este interfața: Plumber transformă funcții R în endpoint-uri HTTP.
# Pornire: vezi run_api.R
# ==============================================================================

library(plumber)
library(DBI)
library(RPostgres)
library(jsonlite)

# --- Conexiune: credențialele vin din variabile de mediu, nu din cod ----------
conecteaza <- function() {
  dbConnect(RPostgres::Postgres(),
            host     = Sys.getenv("PGHOST", "localhost"),
            port     = as.integer(Sys.getenv("PGPORT", "5432")),
            dbname   = Sys.getenv("PGDATABASE", "seminar07112026"),
            user     = Sys.getenv("PGUSER", "seminar"),
            password = Sys.getenv("PGPASSWORD"))
}

# Rulează o interogare și închide conexiunea, orice s-ar întâmpla
interogheaza <- function(sql, params = list()) {
  con <- conecteaza()
  on.exit(dbDisconnect(con))
  # RPostgres refuză params = list() la o interogare fără $1, $2...
  # („Query does not require parameters”), deci îi trimitem doar când există
  if (length(params) == 0) dbGetQuery(con, sql) else dbGetQuery(con, sql, params = params)
}

# GeoJSON construit direct în PostGIS (rapid, fără pachete în plus)
feature_collection <- function(subquery, params = list()) {
  sql <- sprintf("
    SELECT json_build_object(
      'type', 'FeatureCollection',
      'features', COALESCE(json_agg(ST_AsGeoJSON(t.*)::json), '[]'::json)
    )::text AS gj
    FROM (%s) t", subquery)
  interogheaza(sql, params)$gj
}

# Parametri numerici validați: valoare invalidă -> valoarea implicită, apoi plafonată
ca_intreg <- function(x, implicit, maxim = Inf) {
  v <- suppressWarnings(as.integer(x))
  if (length(v) != 1 || is.na(v) || v < 0) v <- as.integer(implicit)
  as.integer(min(v, maxim))
}

ca_numar <- function(x) {
  v <- suppressWarnings(as.numeric(x))
  if (length(v) != 1 || is.na(v)) stop("Parametru numeric lipsă sau invalid: ", x)
  v
}

#* @apiTitle Cartier Digital API
#* @apiDescription Clădiri și drumuri OSM (București) din PostGIS, cu populație sintetică și capacitate de trafic.

#* Permite apeluri din dashboard-ul OpenLayers (CORS)
#* @filter cors
function(req, res) {
  res$setHeader("Access-Control-Allow-Origin", "*")
  if (req$REQUEST_METHOD == "OPTIONS") {
    res$setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
    res$setHeader("Access-Control-Allow-Headers", "Content-Type")
    res$status <- 200
    return(list())
  }
  plumber::forward()
}

#* Verifică dacă API-ul și baza de date răspund
#* @serializer unboxedJSON
#* @get /health
function() {
  v <- interogheaza("SELECT postgis_version() AS postgis")
  list(status = "ok", postgis = v$postgis, ora = format(Sys.time()))
}

#* Statistici generale pentru cartier
#* @get /statistici
function() {
  b <- interogheaza("SELECT count(*)::int AS cladiri,
                            sum(nr_locuitori)::int AS locuitori,
                            round(avg(regim_inaltime)::numeric, 1)::float AS etaje_medii
                     FROM public.osm_buildings")
  r <- interogheaza("SELECT highway, count(*)::int AS segmente,
                            max(capacitate_trafic)::int AS capacitate
                     FROM public.osm_roads WHERE highway IS NOT NULL
                     GROUP BY highway ORDER BY segmente DESC")
  list(cladiri = b, drumuri_pe_clase = r)
}

#* Clădiri ca GeoJSON, filtrate după numărul de locuitori
#* @param min_locuitori:int Minimul de locuitori (implicit 0)
#* @param doar_cu_nume:bool Doar clădirile cu nume (implicit false)
#* @param limit:int Număr maxim de clădiri (implicit 1000, max 10000)
#* @serializer contentType list(type = "application/geo+json")
#* @get /cladiri
function(min_locuitori = 0, doar_cu_nume = FALSE, limit = 1000) {
  limit <- ca_intreg(limit, 1000, 10000)
  filtru_nume <- if (isTRUE(as.logical(doar_cu_nume))) "AND name IS NOT NULL" else ""
  feature_collection(sprintf("
    SELECT name, arie_sol, regim_inaltime, nr_locuitori, geom
    FROM public.osm_buildings
    WHERE COALESCE(nr_locuitori, 0) >= $1 %s
    ORDER BY nr_locuitori DESC NULLS LAST
    LIMIT $2", filtru_nume),
    list(ca_intreg(min_locuitori, 0), limit))
}

#* Drumuri ca GeoJSON, filtrate după capacitatea de trafic
#* @param min_capacitate:int Capacitate minimă, mașini/h (implicit 0)
#* @param clasa Clasa OSM highway, ex. primary (opțional)
#* @serializer contentType list(type = "application/geo+json")
#* @get /drumuri
function(min_capacitate = 0, clasa = "") {
  if (nzchar(clasa)) {
    feature_collection("
      SELECT name, highway, capacitate_trafic, geom FROM public.osm_roads
      WHERE capacitate_trafic >= $1 AND highway = $2",
      list(ca_intreg(min_capacitate, 0), clasa))
  } else {
    feature_collection("
      SELECT name, highway, capacitate_trafic, geom FROM public.osm_roads
      WHERE capacitate_trafic >= $1",
      list(ca_intreg(min_capacitate, 0)))
  }
}

#* Clădirile aflate la cel mult o anumită distanță de un punct
#* @param lon:double Longitudine (WGS84)
#* @param lat:double Latitudine (WGS84)
#* @param raza:int Raza în metri (implicit 300, max 2000)
#* @serializer contentType list(type = "application/geo+json")
#* @get /cladiri/aproape
function(lon, lat, raza = 300) {
  raza <- ca_intreg(raza, 300, 2000)
  feature_collection("
    SELECT name, nr_locuitori,
           round(ST_Distance(geom::geography,
                 ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography))::int AS distanta_m,
           geom
    FROM public.osm_buildings
    WHERE ST_DWithin(geom::geography,
                     ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography, $3)
    ORDER BY distanta_m",
    list(ca_numar(lon), ca_numar(lat), raza))
}

#* Descarcă atributele clădirilor ca CSV (separator ; și UTF-8 cu BOM, pentru Excel)
#* @serializer contentType list(type = "text/csv; charset=utf-8")
#* @get /cladiri/csv
function(res) {
  d <- interogheaza("SELECT name, arie_sol, regim_inaltime, nr_locuitori,
                            round(ST_X(ST_PointOnSurface(geom))::numeric, 6) AS lon,
                            round(ST_Y(ST_PointOnSurface(geom))::numeric, 6) AS lat
                     FROM public.osm_buildings ORDER BY nr_locuitori DESC NULLS LAST")
  res$setHeader("Content-Disposition", 'attachment; filename="cartier_digital_cladiri.csv"')
  tc <- textConnection("csv_txt", "w", local = TRUE)
  write.csv2(d, tc, row.names = FALSE, na = "")
  close(tc)
  paste0("\ufeff", paste(csv_txt, collapse = "\n"))
}

# ==============================================================================
# MODUL ANALITIC WHAT-IF: POST /simulare-trafic
# Întrebarea: „Ce se întâmplă dacă modificăm capacitatea unor străzi?”
#   1. selectează străzile (după nume, clasă, capacitate sau o linie desenată);
#   2. aplică scenariul de capacitate (0 = închidere, 0.5 = jumătate, 1.5 = +50%);
#   3. calculează on the fly, în PostGIS, un buffer în metri în jurul lor
#      (EPSG:3844 Stereo 70, ca distanțele să fie corecte în România);
#   4. numără clădirile și locuitorii (sintetici) din zona de influență.
# Totul se calculează într-o singură interogare SQL; R doar validează și ambalează.
# ==============================================================================

# Parser propriu: corpul JSON rămâne brut, ca un JSON invalid să primească 400
# cu mesaj clar (nu 500 de la Plumber) și geometria să nu fie transformată
plumber::register_parser("json_brut", function(...) function(value, ...) value,
                         fixed = c("application/json", "text/plain"), verbose = FALSE)

# Eroare de validare -> răspuns 400 cu mesaj clar (nu 500)
eroare_400 <- function(mesaj) {
  stop(structure(class = c("eroare_validare", "error", "condition"),
                 list(message = mesaj, call = NULL)))
}

# Corpul JSON citit brut, ca geometria GeoJSON să rămână neatinsă
citeste_body <- function(req) {
  txt <- if (length(req$bodyRaw)) rawToChar(req$bodyRaw) else req$postBody
  if (is.null(txt) || !nzchar(trimws(txt))) return(list())
  b <- tryCatch(jsonlite::fromJSON(txt, simplifyVector = FALSE),
                error = function(e) eroare_400("Corpul cererii nu este JSON valid."))
  if (!is.list(b) || (length(b) && is.null(names(b))))
    eroare_400("Corpul cererii trebuie să fie un obiect JSON: {\"raza\": 100, ...}.")
  b
}

# Corpul JSON + parametrii din URL (Swagger îi trimite pe cei simpli în URL).
# Dacă un câmp apare în ambele locuri, câștigă corpul JSON.
citeste_cerere <- function(req) {
  b <- citeste_body(req)
  q <- req$argsQuery
  for (n in setdiff(names(q), names(b))) b[[n]] <- q[[n]]
  if (is.character(b$geometrie) && length(b$geometrie) == 1 && nzchar(trimws(b$geometrie)))
    b$geometrie <- tryCatch(jsonlite::fromJSON(b$geometrie, simplifyVector = FALSE),
                            error = function(e) eroare_400("'geometrie' nu este GeoJSON valid."))
  b
}

val_numar <- function(x, implicit, minim, maxim, nume) {
  if (is.null(x)) return(implicit)
  v <- suppressWarnings(as.numeric(x))
  if (length(v) != 1 || is.na(v)) eroare_400(sprintf("'%s' trebuie să fie un număr.", nume))
  if (v < minim || v > maxim)
    eroare_400(sprintf("'%s' trebuie să fie între %s și %s.", nume, minim, maxim))
  v
}

val_text <- function(x, max_car, nume) {
  if (is.null(x)) return(NA_character_)
  if (!is.character(x) || length(x) != 1) eroare_400(sprintf("'%s' trebuie să fie text.", nume))
  x <- trimws(x)
  if (!nzchar(x)) return(NA_character_)
  if (nchar(x) > max_car) eroare_400(sprintf("'%s' are mai mult de %d caractere.", nume, max_car))
  x
}

# Acceptă o geometrie GeoJSON sau un Feature; întoarce textul GeoJSON pentru PostGIS
val_geometrie <- function(x) {
  # gol = lipsă: Swagger trimite {} sau "" pentru câmpul necompletat
  if (is.null(x) || length(x) == 0) return(NA_character_)
  if (is.character(x) && length(x) == 1 && !nzchar(trimws(x))) return(NA_character_)
  if (is.list(x) && identical(x$type, "Feature")) x <- x$geometry
  tipuri <- c("Point", "MultiPoint", "LineString", "MultiLineString", "Polygon", "MultiPolygon")
  if (!is.list(x) || !isTRUE(x$type %in% tipuri) || is.null(x$coordinates))
    eroare_400("'geometrie' trebuie să fie GeoJSON (Point, LineString, Polygon...) în WGS84.")
  txt <- as.character(jsonlite::toJSON(x, auto_unbox = TRUE, digits = NA))
  if (nchar(txt) > 200000) eroare_400("'geometrie' este prea mare.")
  txt
}

descrie_scenariul <- function(factor) {
  if (factor == 0) return("închidere")
  if (factor < 1) return(sprintf("reducerea capacității cu %d%%", round((1 - factor) * 100)))
  if (factor == 1) return("capacitate neschimbată (doar zona de influență)")
  sprintf("creșterea capacității cu %d%%", round((factor - 1) * 100))
}

# Acordul numeralului în română: 1 segment, 5 segmente, 20 de segmente
plural_ro <- function(n, sg, pl) {
  n <- round(n)
  if (n == 1) return(paste("1", sg))
  r <- n %% 100
  sprintf(if (n > 0 && (r == 0 || r >= 20)) "%s de %s" else "%s %s", format_ro(n), pl)
}

# Răspuns JSON scris direct (NULL -> null, coordonate fără rotunjire),
# cu GeoJSON-ul din PostGIS lipit ca text, fără să mai treacă prin R
raspuns_json <- function(x, geojson = NULL) {
  txt <- as.character(jsonlite::toJSON(x, auto_unbox = TRUE, digits = NA, null = "null", na = "null"))
  # lipire cu substr, nu cu sub(): în sub() backslash-urile din GeoJSON (\" în nume) s-ar pierde
  if (!is.null(geojson) && !is.na(geojson))
    txt <- paste0(substr(txt, 1, nchar(txt) - 1), ',"geojson":', geojson, "}")
  txt
}

format_ro <- function(x) format(x, big.mark = ".", decimal.mark = ",", scientific = FALSE, trim = TRUE)

SQL_SIMULARE <- "
WITH desen AS (                     -- 0. geometria desenată (opțională), în Stereo 70
  SELECT g, ST_Buffer(g, $8::float8) AS zona_captare
  FROM (SELECT ST_Transform(ST_SetSRID(ST_GeomFromGeoJSON($4::text), 4326), 3844) AS g) x
  WHERE $4::text IS NOT NULL
),
sel AS (                            -- 1. străzile din scenariu
  SELECT r.name, r.highway, COALESCE(r.capacitate_trafic, 0) AS cap,
         r.geom, ST_Transform(r.geom, 3844) AS g
  FROM public.osm_roads r
  WHERE ($1::text IS NULL OR r.name ILIKE '%' || $1::text || '%')
    AND ($2::text IS NULL OR r.highway = $2::text)
    AND COALESCE(r.capacitate_trafic, 0) >= $3::int
    AND ($4::text IS NULL OR EXISTS (
          SELECT 1 FROM desen d
          WHERE ST_DWithin(ST_Transform(r.geom, 3844), d.g, $8::float8)
            AND (ST_Dimension(d.g) = 0      -- punct: strada cea mai apropiată
                 OR ST_Length(ST_Intersection(ST_Transform(r.geom, 3844), d.zona_captare))
                    >= LEAST(0.5 * ST_Length(ST_Transform(r.geom, 3844)), 3 * $8::float8))))
),
zona AS (                           -- 2. bufferul, în metri (Stereo 70)
  SELECT ST_Union(g) AS linii,
         ST_Buffer(ST_Union(g), $5::float8, 'quad_segs=8') AS buf
  FROM sel
),
zona4326 AS (SELECT ST_Transform(buf, 4326) AS buf FROM zona),
cand AS (                           -- 3a. prefiltru rapid pe indexul GIST
  SELECT b.name, COALESCE(b.nr_locuitori, 0) AS locuitori,
         COALESCE(b.arie_sol, 0) AS arie_sol, b.geom,
         ST_MakeValid(ST_Transform(b.geom, 3844)) AS g
  FROM public.osm_buildings b, zona4326 z
  WHERE z.buf IS NOT NULL AND b.geom && z.buf
),
af AS (                             -- 3b. test exact + distanță + pondere
  SELECT c.name, c.locuitori, c.arie_sol, c.geom,
         ST_Distance(c.g, z.linii) AS dist,
         CASE WHEN $6::text = 'proportional' AND ST_Area(c.g) > 0
              THEN LEAST(ST_Area(ST_Intersection(c.g, z.buf)) / ST_Area(c.g), 1)
              ELSE 1 END AS pondere
  FROM cand c, zona z
  WHERE ST_Intersects(c.g, z.buf)
)
SELECT json_build_object(
  'strazi', (SELECT json_build_object(
      'segmente', count(*),
      'segmente_cu_nume', count(name),
      'lungime_km', COALESCE(round((sum(ST_Length(g)) / 1000)::numeric, 2), 0),
      -- capacitatea NU se adună pe segmente (o stradă e tăiată în multe bucăți):
      -- medie ponderată cu lungimea + capacitate × km pentru rețea
      'capacitate_actuala', COALESCE(round(sum(cap * ST_Length(g)) / NULLIF(sum(ST_Length(g)), 0))::int, 0),
      'capacitate_vehicul_km', COALESCE(round(sum(cap * ST_Length(g)) / 1000)::int, 0),
      'pe_clase', (SELECT COALESCE(json_agg(k ORDER BY k.lungime_km DESC), '[]'::json)
                   FROM (SELECT highway AS clasa, count(*) AS segmente,
                                round((sum(ST_Length(g)) / 1000)::numeric, 2) AS lungime_km,
                                max(cap) AS capacitate
                         FROM sel GROUP BY highway) k)
    ) FROM sel),
  'impact', (SELECT json_build_object(
      'cladiri', count(*),
      'cladiri_cu_nume', count(name),
      'locuitori', COALESCE(round(sum(locuitori * pondere))::int, 0),
      'arie_sol_m2', COALESCE(round(sum(arie_sol * pondere))::int, 0)
    ) FROM af),
  'pe_benzi', (SELECT COALESCE(json_agg(x ORDER BY x.banda), '[]'::json) FROM (
      SELECT LEAST(floor(dist / ($5::float8 / 3)), 2)::int AS banda,
             count(*) AS cladiri, round(sum(locuitori * pondere))::int AS locuitori
      FROM af GROUP BY 1) x)
)::text AS rezultat,
CASE WHEN $7::boolean THEN json_build_object(
      'zona', (SELECT ST_AsGeoJSON(buf, 6)::json FROM zona4326),
      'strazi', (SELECT json_build_object('type', 'FeatureCollection', 'features',
                   COALESCE(json_agg(ST_AsGeoJSON(s.*, 'geom', 6)::json), '[]'::json))
                 FROM (SELECT name, highway, cap AS capacitate_trafic, geom FROM sel) s),
      'cladiri', (SELECT json_build_object('type', 'FeatureCollection', 'features',
                   COALESCE(json_agg(ST_AsGeoJSON(f.*, 'geom', 6)::json), '[]'::json))
                  FROM (SELECT name, locuitori AS nr_locuitori, round(dist)::int AS distanta_m,
                               round(pondere::numeric, 2) AS pondere, geom FROM af) f)
    )::text END AS geojson"

#* Simulare what-if: buffer spațial în jurul unor străzi, cu clădirile și locuitorii afectați
#* @description Corp JSON. Selecție (cel puțin una): `strada` (nume, potrivire parțială),
#*   `clasa` (OSM highway, ex. primary), `min_capacitate` (mașini/h), `geometrie`
#*   (GeoJSON WGS84; se iau străzile aflate la cel mult `toleranta` m de ea).
#*   Scenariu: `raza` (m, 10–1000, implicit 100), `factor_capacitate` (0 = închidere,
#*   0.5 = jumătate, 1.5 = +50%; implicit 0), `metoda` ("intersectie" = clădirea întreagă
#*   dacă atinge zona; "proportional" = locuitori după fracția de arie din zonă),
#*   `includ_geometrie` (true = întoarce și zona, străzile și clădirile ca GeoJSON).
#* @param strada:str Numele străzii (potrivire parțială, fără diacritice obligatorii)
#* @param clasa:str Clasa OSM highway: primary, secondary, tertiary, residential...
#* @param min_capacitate:int Capacitatea minimă a străzilor selectate (mașini/h)
#* @param geometrie:object Linie/poligon GeoJSON desenat pe hartă (WGS84)
#* @param toleranta:dbl Distanța de captare față de geometrie, în metri (implicit 15)
#* @param raza:dbl Raza bufferului în metri (implicit 100)
#* @param factor_capacitate:dbl Factorul aplicat capacității (implicit 0 = închidere)
#* @param metoda:str intersectie (implicit) sau proportional
#* @param includ_geometrie:bool Include GeoJSON în răspuns (implicit false)
#* @parser json_brut
#* @serializer contentType list(type = "application/json; charset=utf-8")
#* @post /simulare-trafic
function(req, res) {
  t0 <- Sys.time()
  tryCatch({
    b <- citeste_cerere(req)
    necunoscute <- setdiff(names(b), c("strada", "clasa", "min_capacitate", "geometrie",
                                       "toleranta", "raza", "factor_capacitate", "metoda",
                                       "includ_geometrie"))
    if (length(necunoscute))
      eroare_400(paste("Câmpuri necunoscute:", paste(necunoscute, collapse = ", ")))

    p <- list(
      strada            = val_text(b$strada, 100, "strada"),
      clasa             = val_text(b$clasa, 40, "clasa"),
      min_capacitate    = as.integer(val_numar(b$min_capacitate, 0, 0, 100000, "min_capacitate")),
      geometrie         = val_geometrie(b$geometrie),
      toleranta         = val_numar(b$toleranta, 15, 1, 200, "toleranta"),
      raza              = val_numar(b$raza, 100, 10, 1000, "raza"),
      factor_capacitate = val_numar(b$factor_capacitate, 0, 0, 3, "factor_capacitate"),
      metoda            = if (is.null(b$metoda)) "intersectie" else b$metoda,
      includ_geometrie  = isTRUE(as.logical(b$includ_geometrie))
    )
    if (!isTRUE(p$metoda %in% c("intersectie", "proportional")))
      eroare_400("'metoda' poate fi doar \"intersectie\" sau \"proportional\".")
    if (is.na(p$strada) && is.na(p$clasa) && is.na(p$geometrie) && p$min_capacitate == 0)
      eroare_400("Alege străzile: dă cel puțin una dintre strada, clasa, min_capacitate (> 0) sau geometrie.")

    q <- interogheaza(SQL_SIMULARE, list(p$strada, p$clasa, p$min_capacitate, p$geometrie,
                                         p$raza, p$metoda, p$includ_geometrie, p$toleranta))
    r <- jsonlite::fromJSON(q$rezultat, simplifyVector = FALSE)

    parametri <- p
    parametri$geometrie <- !is.na(p$geometrie)       # nu retrimitem geometria primită
    parametri[vapply(parametri, function(v) length(v) == 1 && is.na(v), logical(1))] <- NULL

    if (r$strazi$segmente == 0) {
      res$status <- 404
      return(raspuns_json(list(eroare = "Nicio stradă nu corespunde selecției.", parametri = parametri)))
    }

    # Scenariul de capacitate (calculat în R, pe totalurile din PostGIS)
    # Capacitatea: medie ponderată cu lungimea (vehicule/h). Valorile pe segmente nu se adună.
    cap0 <- r$strazi$capacitate_actuala
    cap1 <- round(cap0 * p$factor_capacitate)
    r$strazi$capacitate_scenariu <- cap1
    r$strazi$diferenta_capacitate <- cap1 - cap0
    r$strazi$trafic_de_redistribuit <- max(cap0 - cap1, 0)
    r$strazi$capacitate_vehicul_km_scenariu <- round(r$strazi$capacitate_vehicul_km * p$factor_capacitate)

    # Benzile de distanță: treimi din rază
    pas <- p$raza / 3
    r$pe_benzi <- lapply(r$pe_benzi, function(x) {
      c(list(interval_m = sprintf("%g–%g", round(x$banda * pas), round((x$banda + 1) * pas))), x[-1])
    })

    scenariu <- descrie_scenariul(p$factor_capacitate)
    rezumat <- sprintf(
      "Scenariu: %s pentru %s (%s km, capacitate medie %s vehicule/h). Pe o rază de %g m sunt afectate %s cu aproximativ %s.",
      scenariu, plural_ro(r$strazi$segmente, "segment", "segmente"), format_ro(r$strazi$lungime_km),
      format_ro(cap0), p$raza, plural_ro(r$impact$cladiri, "clădire", "clădiri"),
      plural_ro(r$impact$locuitori, "locuitor", "locuitori"))

    rezultat <- list(
      scenariu  = scenariu,
      rezumat   = rezumat,
      parametri = parametri,
      strazi    = r$strazi,
      impact    = r$impact,
      pe_benzi  = r$pe_benzi,
      nota      = "Locuitorii sunt estimați sintetic (arie × etaje aleatoare / 30 m²), iar capacitatea e o valoare fixă pe clasă de drum.",
      durata_ms = round(as.numeric(difftime(Sys.time(), t0, units = "secs")) * 1000)
    )
    raspuns_json(rezultat, if (p$includ_geometrie) q$geojson)
  },
  eroare_validare = function(e) {
    res$status <- 400
    raspuns_json(list(eroare = conditionMessage(e)))
  },
  error = function(e) {
    res$status <- 500
    message("simulare-trafic: ", conditionMessage(e))   # detaliile rămân în consola R
    raspuns_json(list(eroare = "Eroare la calculul în PostGIS. Vezi consola R pentru detalii."))
  })
}
