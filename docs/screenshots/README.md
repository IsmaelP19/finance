# Screenshots

Este directorio contiene las capturas usadas en la documentación y en la ficha de SideStore.

## Galería actual

- `home.png`: Inicio, con patrimonio, avisos y presupuesto.
- `movements.png`: lista de movimientos cotidianos.
- `investments.png`: evolución de la cartera de inversiones.
- `monthly-summary.png`: resumen mensual, historia «En qué gastaste más».
- Capturadas el 31 de diciembre de 2026 en el simulador iPhone 18 Pro Max (iOS 27.2), con la versión 0.7.133.
- Resolución: 1320 × 2868 píxeles.
- Todos los datos son inventados, con nombres, movimientos e importes verosímiles para mostrar un uso normal de la app. No proceden de cuentas ni operaciones personales.
- El README principal muestra esta galería. El workflow de SideStore copia los cuatro archivos a `screenshots/` en GitHub Pages; la fuente referencia sus URL, ancho y alto en el mismo orden.

## Actualizarla

1. Generar los datos inventados con `python3 scripts/make_demo_data.py demo.json`, importarlos en un simulador de demostración y abrir cada una de las cuatro vistas. No usar nunca una copia real. Revisar que no aparezcan datos personales, notificaciones ni información ajena a la app.
2. Capturar las vistas y sustituir los PNG conservando sus nombres. Actualizar la fecha, el dispositivo y los textos de las vistas indicados aquí y en el README principal.
3. Comprobar la resolución de los cuatro archivos. Si cambia, actualizar `width` y `height` en `scripts/update_sidestore_source.py`. Si se añaden o renombran capturas, actualizar también `SCREENSHOT_FILES`, la lista del workflow y la galería del README.
4. Revisar visualmente los PNG y generar una fuente de prueba local para comprobar las URL, dimensiones y orden de las capturas.
5. Publicar mediante el flujo habitual de `release/*`. El despliegue de Pages publica las imágenes junto con la fuente; comprobar sus URL y actualizar las fuentes en SideStore para ver la galería.

Las capturas son referencias visuales; no garantizan que todos los dispositivos o versiones de iOS se vean exactamente igual.
