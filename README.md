# Cartier Digital – dashboard OpenLayers

Hartă web pentru București: clădirile sunt colorate după numărul estimat de
locuitori, iar străzile după capacitatea de trafic. Un panou „Simulare what-if” apelează
un API REST (R + Plumber + PostGIS) care calculează pe loc ce clădiri și câți locuitori
se află în zona de influență a unor străzi. Proiect de seminar (MSIG, Universitatea din București).

Datele sunt descărcate din OpenStreetMap, procesate în PostgreSQL/PostGIS și exportate ca GeoJSON
printr-un flux de lucru în R (`app.R` din proiectul-părinte).

## Conținut

```
dashboard_urban/
├── index.html      # pagina hărții (OpenLayers 9 din CDN) + panoul de simulare
├── main.js         # straturi, stiluri, pop-up, apelurile către API
├── style.css       # stilul hărții, al pop-up-ului și al panoului
├── api/
│   ├── plumber.R   # API-ul REST peste PostGIS (endpoint-uri GET + POST /simulare-trafic)
│   └── run_api.R   # pornește API-ul local; parola se cere la rulare
└── DATA/
    ├── cartier_digital_cladiri.geojson   # clădiri: arie_sol, regim_inaltime, nr_locuitori
    └── cartier_digital_drumuri.geojson   # drumuri: capacitate_trafic (mașini/h)
```

## Rulare locală

Fișierele GeoJSON se încarcă doar printr-un server, nu din `index.html` deschis direct din Finder:

```bash
npx serve          # sau: python3 -m http.server 8000
```

Apoi deschide adresa afișată în terminal, de exemplu `http://localhost:3000`.

## API-ul (R + Plumber)

API-ul citește direct din baza PostGIS. Fără el, harta funcționează, dar panoul de simulare nu.

**Cerințe:** R cu pachetele `plumber`, `DBI`, `RPostgres` și `jsonlite` (le instalează `run_api.R`),
plus o bază PostgreSQL/PostGIS cu tabelele `public.osm_roads` și `public.osm_buildings`.

**Pornire** (în consola R):

```r
source("api/run_api.R")   # cere parola; API-ul pornește la http://127.0.0.1:8000
```

Conexiunea se configurează prin variabile de mediu: `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`
și `PGPASSWORD`. Parola nu se scrie în cod. Documentația interactivă (Swagger) e la
`http://127.0.0.1:8000/__docs__/`.

| Endpoint | Rol |
|---|---|
| `GET /health` | verifică API-ul și baza de date |
| `GET /statistici` | sumar: clădiri, locuitori, drumuri pe clase |
| `GET /cladiri`, `GET /drumuri` | GeoJSON filtrat |
| `GET /cladiri/aproape?lon=&lat=&raza=` | clădiri în jurul unui punct |
| `GET /cladiri/csv` | atributele clădirilor, CSV pentru Excel |
| `POST /simulare-trafic` | what-if: buffer în jurul străzilor → clădiri și locuitori afectați |

Exemplu:

```bash
curl -X POST http://127.0.0.1:8000/simulare-trafic \
  -H "Content-Type: application/json" \
  -d '{"clasa":"primary","raza":150,"factor_capacitate":0.5}'
```

**Dashboard + API, local:** pornește API-ul în R, apoi în Terminal, din `dashboard_urban`,
rulează `python3 -m http.server 3000` și deschide `http://localhost:3000`. Pentru un API aflat
la altă adresă, deschide `index.html?api=https://adresa-api`.

## Publicare pe GitHub Pages

Settings → Pages → Source: *Deploy from a branch* → `main` / `(root)`.
Harta va fi disponibilă la `https://<utilizator>.github.io/<repo>/`.

## Actualizarea datelor

Fișierele GeoJSON se regenerează din R, din folderul-părinte `R-project`:

```r
shiny::runApp("app.R")   # exportă în dashboard_urban/DATA/
```

## Simbologie

| Strat | Clase |
|---|---|
| Drumuri | ≥2000 roșu · ≥1000 portocaliu · ≥500 chihlimbar · ≥250 galben · restul gri (mașini/h) |
| Clădiri | ≤25 · 26–75 · >75 locuitori (nuanțe verde-albastru) |

## Limitări

- **Simularea merge doar cu API-ul pornit.** Pe GitHub Pages sau Netlify, harta se încarcă, dar
  panoul de simulare are nevoie de un API găzduit online.
- **Populația este sintetică:** regimul de înălțime e aleator (1–6 etaje), iar numărul de locuitori se calculează ca arie × etaje / 30 m².
- **Capacitatea de trafic** e o valoare fixă pe clasă de drum, nu una măsurată.
- **Doar elementele cu nume:** sunt incluse 571 de clădiri și 1.128 de străzi.

## Date și licență

Date © contribuitorii [OpenStreetMap](https://www.openstreetmap.org/copyright), licență ODbL.
Hărți de fundal © OpenStreetMap.
