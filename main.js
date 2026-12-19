document.addEventListener('DOMContentLoaded', () => {

    // 1. Referințe DOM și inițializare Overlay pentru Pop-up
    const popupContainer = document.getElementById('popup');
    const popupContent = document.getElementById('popup-content');

    const popupOverlay = new ol.Overlay({
        element: popupContainer,
        positioning: 'bottom-center',
        stopEvent: false,
        offset: [0, -12]
    });

    // ==========================================================================
    // 2. Funcții de calcul și stilizare pentru Străzi (osm_roads.geojson)
    // ==========================================================================
    function getTrafficCapacity(feature) {
        const highway = feature.get('highway');
        
        // Dacă atributul 'highway' există în GeoJSON, aplicăm direct regula de alocare
        if (highway) {
            if (highway === 'primary') return 2000;
            if (highway === 'secondary') return 1000;
            if (highway === 'tertiary') return 500;
            if (highway === 'residential' || highway === 'unclassified') return 250;
            return 50;
        }

        // Dacă atributul 'capacitate_trafic' a fost deja precalculat în GeoJSON,
        // îl extragem și aliniez valoarea de 200 (residential/unclassified din DB) la 250
        const existingCap = Number(feature.get('capacitate_trafic'));
        if (!isNaN(existingCap) && existingCap > 0) {
            if (existingCap === 200) return 250;
            return existingCap;
        }

        return 50;
    }

    function styleRoads(feature) {
        const trafic = getTrafficCapacity(feature);
        
        let strokeColor = '#94a3b8';
        let strokeWidth = 1.5;

        if (trafic >= 2000) {
            strokeColor = '#b91c1c'; // Roșu intens - Primary (2000 mașini)
            strokeWidth = 4.5;
        } else if (trafic >= 1000) {
            strokeColor = '#ea580c'; // Portocaliu închis - Secondary (1000 mașini)
            strokeWidth = 3.5;
        } else if (trafic >= 500) {
            strokeColor = '#f59e0b'; // Chihlimbar - Tertiary (500 mașini)
            strokeWidth = 2.5;
        } else if (trafic >= 250) {
            strokeColor = '#eab308'; // Galben - Residential / Unclassified (250 mașini)
            strokeWidth = 2.0;
        }

        return new ol.style.Style({
            stroke: new ol.style.Stroke({
                color: strokeColor,
                width: strokeWidth
            })
        });
    }

    // ==========================================================================
    // 3. Funcție de stilizare Choropleth pentru Clădiri (osm_buildings.geojson)
    // Gradient în 3 trepte: nuanțe de verde-albastru, opacitate = 0.8
    // ==========================================================================
    function styleBuildings(feature) {
        const locuitori = Number(feature.get('nr_locuitori')) || 0;
        let fillColor;

        if (locuitori <= 25) {
            // Treapta 1 (Valori mici): Verde-albastru deschis (opacitate 0.8)
            fillColor = 'rgba(168, 221, 181, 0.8)';
        } else if (locuitori <= 75) {
            // Treapta 2 (Valori medii): Verde-albastru mediu / Teal (opacitate 0.8)
            fillColor = 'rgba(67, 162, 202, 0.8)';
        } else {
            // Treapta 3 (Valori mari): Verde-albastru închis (opacitate 0.8)
            fillColor = 'rgba(8, 104, 172, 0.8)';
        }

        return new ol.style.Style({
            fill: new ol.style.Fill({
                color: fillColor
            }),
            stroke: new ol.style.Stroke({
                color: 'rgba(15, 23, 42, 0.5)',
                width: 1
            })
        });
    }

    // ==========================================================================
    // 4. Definirea straturilor vectoriale din folderul DATA
    // ==========================================================================
    const buildingsLayer = new ol.layer.Vector({
        source: new ol.source.Vector({
            url: 'DATA/cartier_digital_cladiri.geojson',
            format: new ol.format.GeoJSON()
        }),
        style: styleBuildings
    });

    const roadsLayer = new ol.layer.Vector({
        source: new ol.source.Vector({
            url: 'DATA/cartier_digital_drumuri.geojson',
            format: new ol.format.GeoJSON()
        }),
        style: styleRoads
    });

    // ==========================================================================
    // 5. Inițializarea hărții OpenLayers
    // ==========================================================================
    const map = new ol.Map({
        target: 'map',
        layers: [
            new ol.layer.Tile({
                source: new ol.source.OSM()
            }),
            buildingsLayer,
            roadsLayer
        ],
        overlays: [popupOverlay],
        view: new ol.View({
            center: ol.proj.fromLonLat([26.1025, 44.4268]),
            zoom: 14,
            minZoom: 3,
            maxZoom: 20
        })
    });

    // Centrare automată pe extinderea datelor imediat ce clădirile s-au încărcat
    buildingsLayer.getSource().once('change', () => {
        if (buildingsLayer.getSource().getState() === 'ready') {
            const extent = buildingsLayer.getSource().getExtent();
            if (!ol.extent.isEmpty(extent)) {
                map.getView().fit(extent, { padding: [50, 50, 50, 50], maxZoom: 17, duration: 800 });
            }
        }
    });

    // ==========================================================================
    // 5b. Modulul what-if: legătura cu API-ul Plumber (POST /simulare-trafic)
    //     Adresa API-ului se poate schimba din URL: index.html?api=http://adresa:port
    // ==========================================================================
    const API_URL = (new URLSearchParams(window.location.search).get('api') || 'http://127.0.0.1:8000')
        .replace(/\/+$/, '');

    const el = (id) => document.getElementById(id);
    const fmt = (n) => Number(n).toLocaleString('ro-RO');
    const escapeHtml = (s) => String(s ?? '').replace(/[&<>"']/g,
        (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

    // Culorile benzilor de distanță (aproape → departe)
    const CULORI_BENZI = ['#991b1b', '#dc2626', '#f87171'];
    let ultimaRaza = 100;

    const simZonaLayer = new ol.layer.Vector({
        source: new ol.source.Vector(),
        style: new ol.style.Style({
            fill: new ol.style.Fill({ color: 'rgba(220, 38, 38, 0.10)' }),
            stroke: new ol.style.Stroke({ color: '#dc2626', width: 2, lineDash: [8, 6] })
        })
    });

    const simCladiriLayer = new ol.layer.Vector({
        source: new ol.source.Vector(),
        style: (feature) => {
            const dist = Number(feature.get('distanta_m')) || 0;
            const banda = Math.min(Math.floor(dist / (ultimaRaza / 3)), 2);
            return new ol.style.Style({
                fill: new ol.style.Fill({ color: CULORI_BENZI[banda] + 'd9' }),
                stroke: new ol.style.Stroke({ color: '#450a0a', width: 1 })
            });
        }
    });

    const simStraziLayer = new ol.layer.Vector({
        source: new ol.source.Vector(),
        style: [
            new ol.style.Style({ stroke: new ol.style.Stroke({ color: '#ffffff', width: 9 }) }),
            new ol.style.Style({ stroke: new ol.style.Stroke({ color: '#7c3aed', width: 5 }) })
        ]
    });

    const desenLayer = new ol.layer.Vector({
        source: new ol.source.Vector(),
        style: new ol.style.Style({
            stroke: new ol.style.Stroke({ color: '#0f172a', width: 3, lineDash: [4, 6] })
        })
    });

    [simZonaLayer, simCladiriLayer, simStraziLayer, desenLayer].forEach((l) => map.addLayer(l));

    const geojsonFormat = new ol.format.GeoJSON({
        dataProjection: 'EPSG:4326',
        featureProjection: map.getView().getProjection()
    });

    // --- Starea API-ului ------------------------------------------------------
    const apiStatus = el('api-status');
    function seteazaStatus(clasa, text) {
        apiStatus.className = 'api-status ' + clasa;
        apiStatus.textContent = text;
    }

    async function verificaApi() {
        try {
            const r = await fetch(API_URL + '/health', { cache: 'no-store' });
            if (!r.ok) throw new Error('HTTP ' + r.status);
            seteazaStatus('api-ok', '● API conectat (' + API_URL + ')');
            return true;
        } catch (e) {
            seteazaStatus('api-oprit',
                '● API-ul nu răspunde la ' + API_URL + '. Pornește-l în R cu source("run_api.R").');
            return false;
        }
    }
    verificaApi();

    // --- Lista de străzi pentru completare automată ---------------------------
    roadsLayer.getSource().once('featuresloadend', () => {
        const nume = new Set();
        roadsLayer.getSource().getFeatures().forEach((f) => { if (f.get('name')) nume.add(f.get('name')); });
        el('lista-strazi').innerHTML = [...nume]
            .sort((a, b) => a.localeCompare(b, 'ro'))
            .map((n) => `<option value="${escapeHtml(n)}"></option>`)
            .join('');
    });

    // --- Modul de selecție: nume / clasă / desen ------------------------------
    let draw = null;
    let geometrieDesen = null;

    function modCurent() {
        return document.querySelector('input[name="mod"]:checked').value;
    }

    function opresteDesenul() {
        if (draw) { map.removeInteraction(draw); draw = null; }
        el('sim-deseneaza').classList.remove('activ');
    }

    document.querySelectorAll('input[name="mod"]').forEach((radio) => {
        radio.addEventListener('change', () => {
            const mod = modCurent();
            document.querySelectorAll('.sim-camp[data-mod]').forEach((c) => {
                c.hidden = c.dataset.mod !== mod;
            });
            if (mod !== 'desen') opresteDesenul();
        });
    });

    el('sim-deseneaza').addEventListener('click', () => {
        opresteDesenul();
        desenLayer.getSource().clear();
        geometrieDesen = null;
        popupOverlay.setPosition(undefined);
        draw = new ol.interaction.Draw({ source: desenLayer.getSource(), type: 'LineString', stopClick: true });
        draw.on('drawend', (evt) => {
            const geom = evt.feature.getGeometry();
            geometrieDesen = geojsonFormat.writeGeometryObject(geom);
            const lungime = Math.round(ol.sphere.getLength(geom));
            el('sim-desen-info').textContent = `Linie desenată: ${fmt(lungime)} m. Rulează simularea sau desenează din nou.`;
            setTimeout(opresteDesenul, 0); // după dublu-clic, ca să nu facă zoom
        });
        map.addInteraction(draw);
        el('sim-deseneaza').classList.add('activ');
        el('sim-desen-info').textContent = 'Clic pentru fiecare punct, dublu-clic ca să termini.';
    });

    // Clic pe o stradă în modul „după nume” → completează câmpul
    map.on('singleclick', (evt) => {
        if (draw || modCurent() !== 'strada') return;
        map.forEachFeatureAtPixel(evt.pixel, (feature) => {
            if (feature.get('name')) el('sim-strada').value = feature.get('name');
            return true;
        }, { layerFilter: (l) => l === roadsLayer || l === simStraziLayer });
    });

    el('sim-raza').addEventListener('input', (e) => { el('sim-raza-val').textContent = e.target.value; });

    // --- Rularea simulării ----------------------------------------------------
    const rezultatBox = el('sim-rezultat');

    function arataMesaj(text, tip = 'eroare') {
        rezultatBox.hidden = false;
        rezultatBox.innerHTML = `<p class="sim-mesaj sim-mesaj-${tip}">${escapeHtml(text)}</p>`;
    }

    function stergeRezultatul() {
        [simZonaLayer, simCladiriLayer, simStraziLayer].forEach((l) => l.getSource().clear());
        rezultatBox.hidden = true;
        rezultatBox.innerHTML = '';
    }

    el('sim-sterge').addEventListener('click', () => {
        stergeRezultatul();
        opresteDesenul();
        desenLayer.getSource().clear();
        geometrieDesen = null;
        el('sim-desen-info').textContent = 'Clic pentru fiecare punct, dublu-clic ca să termini.';
    });

    function afiseazaRezultatul(r) {
        const s = r.strazi;
        const i = r.impact;
        const benzi = (r.pe_benzi || []).map((b, k) => `
            <tr>
                <td><span class="banda" style="background:${CULORI_BENZI[k] || CULORI_BENZI[2]}"></span>${escapeHtml(b.interval_m)} m</td>
                <td>${fmt(b.cladiri)}</td>
                <td>${fmt(b.locuitori)}</td>
            </tr>`).join('');

        rezultatBox.hidden = false;
        rezultatBox.innerHTML = `
            <p class="sim-rezumat">${escapeHtml(r.rezumat)}</p>
            <div class="sim-carduri">
                <div class="sim-card"><span>${fmt(i.locuitori)}</span>locuitori afectați</div>
                <div class="sim-card"><span>${fmt(i.cladiri)}</span>clădiri</div>
                <div class="sim-card"><span>${fmt(s.capacitate_actuala)} → ${fmt(s.capacitate_scenariu)}</span>vehicule/h (medie pe stradă)</div>
                <div class="sim-card"><span>${fmt(s.trafic_de_redistribuit)}</span>vehicule/h de redistribuit</div>
            </div>
            <table class="sim-benzi">
                <thead><tr><th>Distanța</th><th>Clădiri</th><th>Locuitori</th></tr></thead>
                <tbody>${benzi}</tbody>
            </table>
            <p class="sim-nota">${escapeHtml(r.nota)} Calculat în ${fmt(r.durata_ms)} ms.</p>`;
    }

    el('sim-form').addEventListener('submit', async (evt) => {
        evt.preventDefault();
        const mod = modCurent();
        const corp = {
            raza: Number(el('sim-raza').value),
            factor_capacitate: Number(el('sim-factor').value),
            metoda: el('sim-metoda').value,
            includ_geometrie: true
        };

        if (mod === 'strada') {
            const strada = el('sim-strada').value.trim();
            if (!strada) return arataMesaj('Scrie numele unei străzi sau dă clic pe una din hartă.', 'info');
            corp.strada = strada;
        } else if (mod === 'clasa') {
            corp.clasa = el('sim-clasa').value;
        } else {
            if (!geometrieDesen) return arataMesaj('Desenează întâi o linie pe hartă.', 'info');
            corp.geometrie = geometrieDesen;
        }

        const buton = el('sim-ruleaza');
        buton.disabled = true;
        buton.textContent = 'Calculez…';

        try {
            const raspuns = await fetch(API_URL + '/simulare-trafic', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify(corp)
            });
            const r = await raspuns.json();
            seteazaStatus('api-ok', '● API conectat (' + API_URL + ')');

            stergeRezultatul();
            if (!raspuns.ok) return arataMesaj(r.eroare || ('Eroare HTTP ' + raspuns.status));

            ultimaRaza = corp.raza;
            if (r.geojson) {
                if (r.geojson.zona) {
                    simZonaLayer.getSource().addFeature(new ol.Feature(geojsonFormat.readGeometry(r.geojson.zona)));
                }
                simStraziLayer.getSource().addFeatures(geojsonFormat.readFeatures(r.geojson.strazi));
                simCladiriLayer.getSource().addFeatures(geojsonFormat.readFeatures(r.geojson.cladiri));
                const extent = simZonaLayer.getSource().getExtent();
                if (!ol.extent.isEmpty(extent)) {
                    map.getView().fit(extent, { padding: [60, 420, 60, 60], maxZoom: 17, duration: 600 });
                }
            }
            afiseazaRezultatul(r);
        } catch (e) {
            const ok = await verificaApi();
            arataMesaj(ok ? 'Răspuns neașteptat de la API: ' + e.message
                          : 'Nu pot contacta API-ul la ' + API_URL + '. Pornește-l în R cu source("run_api.R").');
        } finally {
            buton.disabled = false;
            buton.textContent = 'Rulează simularea';
        }
    });

    el('sim-toggle').addEventListener('click', () => {
        const panou = el('sim-panel');
        const restrans = panou.classList.toggle('restrans');
        el('sim-toggle').textContent = restrans ? '+' : '–';
        el('sim-toggle').setAttribute('aria-expanded', String(!restrans));
    });

    // ==========================================================================
    // 6. Interactivitate (Mouse Events) - Extragere atribute și afișare Pop-up
    // ==========================================================================
    map.on('pointermove', (evt) => {
        if (evt.dragging) {
            popupOverlay.setPosition(undefined);
            return;
        }

        let foundFeature = null;
        let foundLayer = null;

        if (draw) return; // în timpul desenării nu afișăm pop-up

        map.forEachFeatureAtPixel(evt.pixel, (feature, layer) => {
            foundFeature = feature;
            foundLayer = layer;
            return true; // Oprește căutarea la primul element găsit sub cursor
        }, { layerFilter: (l) => l !== simZonaLayer && l !== desenLayer });

        if (foundFeature) {
            map.getTargetElement().style.cursor = 'pointer';
            const nume = foundFeature.get('name') || 'Fără denumire';

            if (foundLayer === buildingsLayer) {
                const nrLocuitori = foundFeature.get('nr_locuitori') ?? 0;
                popupContent.innerHTML = `
                    <div class="popup-header">🏢 ${nume}</div>
                    <div class="popup-metric">
                        <span>Estimare locuitori:</span>
                        <span class="popup-badge">${nrLocuitori} loc.</span>
                    </div>
                `;
            } else if (foundLayer === simCladiriLayer) {
                const pondere = Number(foundFeature.get('pondere'));
                popupContent.innerHTML = `
                    <div class="popup-header">⚠️ ${nume}</div>
                    <div class="popup-metric">
                        <span>Locuitori afectați:</span>
                        <span class="popup-badge popup-badge-impact">${fmt(Math.round((foundFeature.get('nr_locuitori') ?? 0) * (isNaN(pondere) ? 1 : pondere)))} loc.</span>
                    </div>
                    <div class="popup-metric">
                        <span>Distanța până la stradă:</span>
                        <span>${fmt(foundFeature.get('distanta_m') ?? 0)} m</span>
                    </div>
                `;
            } else if (foundLayer === simStraziLayer) {
                popupContent.innerHTML = `
                    <div class="popup-header">🚧 ${nume}</div>
                    <div class="popup-metric">
                        <span>În scenariu, capacitate actuală:</span>
                        <span class="popup-badge popup-badge-impact">${fmt(foundFeature.get('capacitate_trafic') ?? 0)} mașini/h</span>
                    </div>
                `;
            } else if (foundLayer === roadsLayer) {
                const capTrafic = getTrafficCapacity(foundFeature);
                popupContent.innerHTML = `
                    <div class="popup-header">🛣️ ${nume}</div>
                    <div class="popup-metric">
                        <span>Capacitate trafic:</span>
                        <span class="popup-badge">${capTrafic} mașini/h</span>
                    </div>
                `;
            }

            // Afișează pop-up-ul exact la coordonatele mouse-ului
            popupOverlay.setPosition(evt.coordinate);
        } else {
            map.getTargetElement().style.cursor = '';
            popupOverlay.setPosition(undefined);
        }
    });

    console.log("Harta și straturile GeoJSON din folderul DATA au fost inițializate cu succes!");
});