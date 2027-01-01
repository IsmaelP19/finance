# Diseño de Finance

App personal de iPhone en español. Mínimo iOS 26. La pantalla debe poder leerse en dos segundos y rellenarse sin conocer el vocabulario del banco.

## 1. Principios

1. **El dato manda.** Cada pantalla tiene un dato o una acción principal. Lo demás va por debajo en tamaño y contraste.
2. **Una cosa, una vez.** Un dato no se repite en la misma pantalla con otro formato o en otra tarjeta.
3. **Un solo nivel de tarjeta.** Nunca una tarjeta dentro de otra. Dentro de una tarjeta se separa con espacio o con un separador fino.
4. **Primero lo de iOS.** Lista agrupada, barra de navegación, hojas y botones nativos. Liquid Glass lo pone el sistema en barras y controles; el contenido no imita cristal.
5. **Si un texto no cambia lo que hace la persona, se borra.**

## 2. Contenedores

| Caso | Qué usar |
|---|---|
| Formulario o ajustes | `Form`/`List` + `.financeFormContainer()` y cada `Section` con `.financeGlassFormSection()`. Un grupo es una sola tarjeta con separadores |
| Pantalla de lectura con scroll | `ScrollView` + `FinanceBlock("Título") { … }` y `.financeGlassPageBackground()` |
| Lista larga de datos | `List` + `.financeGlassListContainer()`, filas sin caja |
| Tarjeta suelta | `.financeGlassCard()`: superficie lisa, radio 20, sin borde, sombra ni degradado |

- Mismo fondo en todas las pantallas y hojas: `financeGlassPageBackground()` (los contenedores de lista ya lo ponen).
- Márgenes laterales: los del sistema (`.financePageMargins()`; en listas, no fijar `leading`/`trailing`). Son 16 o, en los iPhone grandes, 20: un valor fijo descuadra el título. Entre bloques 24. Dentro de un bloque 12.
- Radios: 20 tarjeta, 12 control o icono. No añadir otros.
- Los mosaicos de métricas (rejillas de cajitas) no se usan: van en filas «etiqueta … valor». **Única excepción:** la rentabilidad de inversiones (`InvestmentPerformanceGrid`), con ganancia en verde y pérdida en rojo. Actualizar una inversión va en la barra flotante `InvestmentUpdateBar`.

## 3. Texto

- Fuentes del sistema por estilo (`.body`, `.subheadline`, `.title2`…) para que sigan el tamaño de letra del iPhone. `system(size:)` solo para el importe principal de una pantalla.
- Títulos de sección: frase normal, sin mayúsculas sostenidas, sin icono y sin subtítulo. `FinanceGlassSectionHeader(title:)`.
- Solo hay pie de sección si explica una consecuencia que no se ve («La deuda no bajará al pagar»).
- Preguntas y palabras de la calle antes que jerga: «Te queda por pagar», no «Pendiente de amortizar». Si hace falta el término del banco (TIN), se explica al lado.
- Plurales correctos («1 pendiente», «2 pendientes»). Los ceros que no aportan no se muestran.
- Meses y días en minúscula dentro de una frase. Al empezar un título, `sentenceCased`, nunca `.capitalized` («Noviembre de 2026»).
- Siempre «transferencia» para mover dinero entre cuentas propias.

## 4. Números

- Importes con `asCurrency` / `masked` y `.monospacedDigit()` en columnas. Un importe nunca se parte en dos líneas: `.lineLimit(1)` y `minimumScaleFactor`.
- Porcentajes con `FinancePercent`: «17,23 %», redondeado y con el valor real (un presupuesto al 185 % pone 185 %). Los repartos usan `FinancePercent.wholeShares`, que suma 100.
- La diferencia entre dos porcentajes se da en puntos («−24 puntos»).

## 5. Color

- Un acento (`financeAccent`) para lo que se puede pulsar.
- **Gasto: color de texto normal. Ingreso: verde. Transferencia: secundario.** El signo distingue, no el rojo.
- Rojo: solo error, borrar, presupuesto superado, saldo negativo o pérdida de una inversión. Naranja: aviso que pide atención.
- El color de una categoría o banco se usa solo en su icono y en gráficos.
- Presupuesto: lleva siempre su gráfica del mes (este mes, media de otros meses y tope). No se sustituye por una barra. En el detalle se desliza entre meses; cada mes se compara con el presupuesto que tenía.
- Los interruptores usan el color del sistema. Nunca rojo.

## 6. Formularios

1. Orden: lo que la persona sabe de memoria, luego lo que tiene que mirar, luego lo opcional.
2. Tres o cuatro grupos como máximo, con títulos que digan qué se pregunta.
3. Lo opcional va plegado («Añadir más datos») o en filas al final, vacío.
4. Nada importante se rellena por su cuenta. Si falta la categoría, se ve «Elegir»; no se pone la primera de la lista.
5. Lo calculable se calcula y se enseña en una frase para comprobar.
6. Cada campo se reconoce como campo: etiqueta a la izquierda, valor a la derecha; lo que abre otra vista lleva `chevron`.
7. Los errores se explican con lo que hay que hacer.

### Selectores: no usar `Menu` ni `Picker` desplegable con datos

El `Menu` nativo deja la etiqueta desincronizada al hacer scroll después de elegir (fallo de UIKit/SwiftUI ya sufrido en Nuevo movimiento). Por eso **tipo de movimiento, cuenta y categoría abren su propia vista**:

- Fila: `FinanceSelectionRow`.
- Vistas: `MovementTypePickerSheet`, `MovementAccountPickerSheet`, `MovementCategoryPickerSheet`.
- Otras listas cortas en formularios: `Picker` con `.pickerStyle(.navigationLink)`.
- `.segmented` es válido para 2–4 opciones fijas y cortas.

## 7. Barra y hojas

- Toda hoja tiene salida visible arriba a la izquierda.
- Consulta: `FinanceCloseButton`. Formulario: `FinanceCancelButton` y `FinanceConfirmButton`. El sistema pone ✕ y ✓.
- En una vista de selección, tocar elige y cierra; no hay que confirmar después.
- Hoja que solo pide un importe → se abre con el teclado puesto.
- `confirmationDialog` va en el botón que lo abre, no en la pantalla: iOS dibuja el globo donde está puesto.
- Títulos de hoja cortos que no se corten.
- El buscador de una lista está oculto y aparece al deslizar hacia abajo: título grande y `displayMode: .automatic`. Con título `.inline`, iOS lo deja a medio plegar.
- Opciones que se entienden solas (gasto, ingreso, transferencia) no llevan texto explicativo.
- Lista agrupada: iOS recorta las esquinas de cada fila aunque su fondo sea transparente. Texto sin tarjeta → en la cabecera de la sección, o con 16 pt de margen lateral.
- Una acción principal por pantalla. Borrar va al final, separado del resto.

## 8. Listas de movimientos

- Agrupadas por día.
- Fila de dos líneas: icono de la **categoría**, concepto e importe; debajo, cuenta. Nada más salvo que cambie el significado (reembolso, pendiente).

## 9. Avisos

- `FinanceNoticeRow`: una fila con icono, frase completa y `chevron`. Dicen qué pasa y con qué («La cuenta Suscripciones se quedará sin saldo el 3 de enero»).
- Varios avisos juntos comparten tarjeta.

## 10. Accesibilidad

- Zonas táctiles de 44 pt. Iconos con etiqueta o marcados como decorativos.
- El color nunca es la única señal.
- Comprobar claro, oscuro, letra grande y saldos ocultos.

## 11. No hacer

- Tarjetas con degradado, manchas de color, halos o sombras decorativas.
- `sparkles`, insignias «NUEVO» duplicadas, frases de ánimo genéricas.
- Subtítulos que repiten el título, manuales de gestos o textos que explican la interfaz.
- Barras flotantes sobre el contenido.
