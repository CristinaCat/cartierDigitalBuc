# Cartier Digital – dashboard OpenLayers

Hartă web statică pentru București: clădirile sunt colorate după numărul estimat de
locuitori, iar străzile după capacitatea de trafic. Proiect de seminar (MSIG, Universitatea din București).

Datele sunt descărcate din OpenStreetMap, procesate în PostgreSQL/PostGIS și exportate ca GeoJSON
printr-un flux de lucru în R (`app.R` din proiectul-părinte).

## Conținut

```
dashboard_urban/
├── index.html      # pagina hărții (OpenLayers 9 din CDN)
├── main.js         # straturi, stiluri, pop-up la trecerea mouse-ului
├── style.css       # stilul hărții și al pop-up-ului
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

- **Populația este sintetică:** regimul de înălțime e aleator (1–6 etaje), iar numărul de locuitori se calculează ca arie × etaje / 30 m².
- **Capacitatea de trafic** e o valoare fixă pe clasă de drum, nu una măsurată.
- **Doar elementele cu nume:** sunt incluse 571 de clădiri și 1.128 de străzi.

## Date și licență

Date © contribuitorii [OpenStreetMap](https://www.openstreetmap.org/copyright), licență ODbL.
Hărți de fundal © OpenStreetMap.
