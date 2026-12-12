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
    // 6. Interactivitate (Mouse Events) - Extragere atribute și afișare Pop-up
    // ==========================================================================
    map.on('pointermove', (evt) => {
        if (evt.dragging) {
            popupOverlay.setPosition(undefined);
            return;
        }

        let foundFeature = null;
        let foundLayer = null;

        map.forEachFeatureAtPixel(evt.pixel, (feature, layer) => {
            foundFeature = feature;
            foundLayer = layer;
            return true; // Oprește căutarea la primul element găsit sub cursor
        });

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