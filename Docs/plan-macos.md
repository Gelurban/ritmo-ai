# Ritmo para Mac

**Propuesta para la versión 1 · macOS 14 o posterior · Swift 6**

Al mirar la barra de menús, debería bastar un segundo para saber si queda cuota suficiente para el resto de la semana. Un clic permite localizar la cuenta que conviene reservar. Al mostrar el escritorio, el widget grande o extragrande ofrece ese mismo detalle sin abrir la aplicación.

El punto de partida es la [maqueta](demo.html), con una mejora que ya incorpora el [panel web](../Server/dashboard.js) y que debe llegar a todas las vistas del Mac. **La media también tiene una barra y su propia marca de ritmo ideal.** Los ejemplos de este documento son ficticios.

**Primera entrega para probar en el Mac.** Un botón de barra, el panel con las siete lecturas de ejemplo y un widget extragrande que abre una cuenta. Comprobar primero que se leen los porcentajes y las marcas en la pantalla del portátil. El siguiente paso es conectar esas vistas al servidor privado, sin instalar clientes de los proveedores en el Mac.

## 1. Qué se ve

### Barra de menús

Un único botón con tres grupos en orden estable. Cada grupo identifica al proveedor, indica el porcentaje disponible y dibuja su barra semanal con la marca de ritmo. El ancho se reserva para tres cifras y el aviso, para evitar que los demás iconos salten al cambiar un valor.

```text
✳ 63% █████│█░░░░ !     ⌘ 37% ████░│░░░░░ ↘   ✦ 61% █████│█░░░░
  Claude                  Codex                 Gemini
```

La segunda línea solo explica el esquema. En el Mac aparecerá una línea. Con una cuenta se muestra su valor. Con varias se muestra su media. Claude usa la cuota general, Codex la semanal y Antigravity la semanal de Gemini. Se omiten los proveedores sin cuentas configuradas.

- **Normal**, por defecto. Tres símbolos distinguibles, cifras de ancho fijo y barras de unos 24 pt. Probar un ancho total de 210–240 pt en el equipo real.
- **Compacta**, para portátiles con poco espacio. Tres símbolos y sus barras de media, sin cifras. Mantener los avisos. Probar un ancho de 115–135 pt.
- **Avisos por proveedor.** Comprobar primero la vigencia de cada lectura. Dar prioridad a `!` si alguna cuota vigente está agotada, luego a `?` si falta un dato esperado o ha caducado y por último a `↘` si hay gasto alto en una cuenta o en la media. Un cero antiguo por sí solo activa `?`. Si otra cuenta sigue agotada con datos vigentes, se conserva `!`. El texto de ayuda y VoiceOver enumeran todas las incidencias. Fable participa en estos avisos, aunque su porcentaje se mantiene separado de la cuota general.

El botón abre el panel al hacer clic. Volver a abrir Ritmo desde Finder también da acceso al panel si macOS oculta el botón por falta de espacio. Ofrecer el modo compacto desde Ajustes.

### Panel desplegable

Probar 410 pt de ancho y hasta 560 pt de alto, limitado por la pantalla. Cabecera y pie fijos. El centro permite desplazarse cuando crece la lista. El objetivo es que quepan cinco cuentas y sus siete lecturas con el tamaño de texto habitual.

```text
Ritmo       Cuota semanal disponible      09:30  ↻

✳ Claude            63% de media    Ideal 50%  +13 pt
                    ██████████│███░░░░░░░
 A   46%   █████│████░░░░░░░░░░░   ↻ 1d 18h   ≈ 28% al final
 B   80%   ███████████████│█░░░░   ↻ 5d  6h   ≈ 20% al final
 ↳ Fable            49% de media    Ideal 50%   −1 pt
                    ██████████│░░░░░░░░░░       A ritmo
 A    0%   ░░░░░│░░░░░░░░░░░░░░░   ↻ 1d 18h   ! Agotada
 B   98%   ███████████████│█████   ↻ 5d  6h   ≈ 92% al final

⌘ Codex             37% de media    Ideal 50%  −13 pt
                    ███████░░░│░░░░░░░░░░       Gasto alto
 R   20%   ████░│░░░░░░░░░░░░░░░   ↻ 1d 18h   Duraría ≈ 1d 7h
 B   54%   ███████████░░░░│░░░░░   ↻ 5d  6h   Duraría ≈ 2d 1h

✦ Antigravity · Gemini
 V   61%   ██████████│██░░░░░░░░   ↻ 3d 12h   ≈ 22% al final

█ Disponible   ░ Gastado   │ Ideal      Abrir web    ⚙
```

**Caso clave.** Fable A está agotada y Fable B conserva un 98 %. La media del 49 % va a ritmo frente al 50 % ideal. En la barra superior sigue apareciendo «Claude 63 % !». Al pasar el puntero se lee «Claude semanal con margen. Fable A agotada». En el panel se distinguen los dos límites y se ve qué cuenta conserva cuota. La media sirve para orientarse. Las cuotas de cuentas distintas son independientes.

Para reproducir el ejemplo, fijar las siete mediciones a las 09:30 y evaluar en ese mismo instante. Los ciclos duran 168 horas. Quedan 42 horas en A y R, 126 en cada B y 84 en V. Así, la marca de cada pareja cae en el 50 % aunque las individuales caigan en el 25 % y el 75 %. El alias B de Claude y el de Codex corresponden a identificadores distintos.

- La fila de cada cuenta es un botón. Al pulsarlo se amplía en el panel para mostrar alias completo, disponible y consumido, tiempo restante, diferencia en puntos, reinicio local exacto, hora de lectura y explicación de la previsión. Una sola fila ampliada a la vez. Escape repliega el detalle y después cierra el panel.
- Para un grupo de una sola cuenta se omite la barra duplicada. La barra de esa cuenta conserva su marca, su diferencia de ritmo y su previsión.
- «Actualizar» (⌘R) consulta el servidor. «Abrir web» abre la raíz del servidor configurado. El menú de opciones incluye Ajustes (⌘,), guía de las barras y Salir (⌘Q). Cerrar el panel conserva la app en la barra.

### Widget de escritorio

La primera versión incluye tres tamaños en la misma ficha de la galería. Elegir **extragrande** para ver el diseño horizontal de la maqueta. Apple admite [`systemExtraLarge` desde macOS 14](https://developer.apple.com/documentation/widgetkit/widgetfamily/systemextralarge). Usar el espacio que proporciona el sistema y sus márgenes. Validar las medidas en el escritorio real.

| Tamaño | Contenido por defecto |
| --- | --- |
| Mediano | Cuatro líneas de resumen. Nombre, porcentaje, barra con marca, diferencia y aviso de cuenta agotada. Fable debajo de Claude. |
| Grande | Cuatro encabezados con media, mini barra y diferencia. Hasta siete filas compactas con alias, porcentaje, barra individual y previsión breve. |
| Extragrande | Cuatro filas. A la izquierda, media con marca, ideal y diferencia. A la derecha, dos columnas de cuentas con sus barras, reinicios y previsiones. |

Si llegan más cuentas, todas cuentan en la media. En el espacio limitado del widget se muestran primero las agotadas, luego las que necesitan revisión y después las de menor margen, con desempate por orden del servidor. Mostrar «+N más» y enlazar al grupo completo. Con [configuración por instancia](https://developer.apple.com/documentation/widgetkit/appintentconfiguration) se puede elegir «Todas» o un proveedor para dar cabida a más cuentas. En el panel se mantiene siempre el orden del servidor.

Una [URL de widget y enlaces por fila](https://developer.apple.com/documentation/widgetkit/linking-to-specific-app-scenes-from-your-widget-or-live-activity) abren el resumen o la fila seleccionada, incluso con Ritmo cerrado. Usar identificadores opacos locales vinculados al servidor activo. Un enlace antiguo o desconocido abre el resumen y nunca modifica la configuración. Si el botón de la barra carece de anclaje visible, presentar el mismo contenido en una ventana auxiliar.

### Lenguaje visual y accesibilidad

Conservar la base oscura de la web, naranja para Claude y Fable, azul para Codex y menta para Gemini. El relleno sólido parte de la izquierda y muestra lo que queda. La parte gastada lleva trama diagonal. La marca blanca de 2 pt con contorno oscuro señala el tiempo restante. Situar las etiquetas fuera de la trayectoria de la marca en espacios estrechos. Ajustar los extremos al píxel para que siga visible al 0 % y al 100 %.

Usar SF del sistema, cifras tabulares y textos localizables en español. En la barra superior adaptar el contraste al fondo y a la selección. En el escritorio probar los [modos de color y vibrante](https://developer.apple.com/design/human-interface-guidelines/widgets) con fondo claro y oscuro. Combinar siempre símbolo, posición o texto con el color. Respetar mayor contraste, reducción de movimiento y tamaños de texto. En espacios reducidos acortar primero la previsión y después pasar al resumen.

VoiceOver leerá cada fila como una unidad, por ejemplo «Claude, Fable, cuenta A. Agotada. Ideal 25 por ciento. Se renueva en un día y dieciocho horas». Ocultar formas decorativas al lector. Verificar recorrido con Tab, activación con espacio o retorno y foco tras cerrar un detalle.

## 2. Conexión y datos

Ritmo Server sigue funcionando en el NAS aunque el Mac esté apagado. El Mac solo necesita acceso al servidor por HTTPS con la identidad autorizada de [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve). Las sesiones, las consultas a proveedores y la gestión de cuentas permanecen en el [servidor](../Server/README.md).

1. En el primer inicio, mostrar «Conectar a Ritmo Server» y la alternativa «Probar con datos ficticios». La demo indica su estado de forma permanente, funciona sin red y se mantiene separada de los datos personales.
2. Introducir el origen HTTPS con puerto opcional. Rechazar credenciales incrustadas, rutas distintas de la raíz, consultas, fragmentos y redirecciones. Usar la validación TLS del sistema. Con «Probar conexión», validar `GET /v1/quotas` antes de guardar. La ruta `/healthz` solo indica que el proceso responde.
3. Mostrar el recuento de cuentas y las que esperan una primera lectura. Ofrecer «Abrir al iniciar sesión» desactivado inicialmente, mediante [SMAppService.mainApp](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp). Indicar cómo añadir Ritmo desde «Editar widgets» en el escritorio.
4. Ajustes permite volver a probar, cambiar de servidor, mostrar los alias en widgets y desvincular. Por privacidad, el widget usa índices de cuenta de forma predeterminada. Conserva el mismo índice para la cuota general y Fable de una cuenta. En la demostración se permiten los alias ficticios del esquema. Confirmar un cambio de servidor solo tras validar el nuevo origen. Al cambiarlo o desvincular, invalidar peticiones pendientes, borrar la caché antigua y solicitar una recarga del widget.

### Contrato que hay que respetar

El [servidor HTTP](../Server/http.js) entrega la [instantánea v1](../Server/state.js) con `version`, `generatedAt`, `intervalSeconds` y `accounts`. Cada cuenta incluye `id`, `provider`, `alias`, `status`, `checkedAt` opcional y `windows`. Una ventana contiene `key`, `durationMinutes`, `usedPercent`, `remainingPercent` y `resetsAt` opcional.

| Proveedor | Ventana reconocida | Grupo de presentación |
| --- | --- | --- |
| `claude` | `weekly` | Claude |
| `claude` | `fable` | Fable, subordinado visualmente a Claude |
| `codex` | `weekly` | Codex |
| `antigravity` | `gemini-weekly` | Antigravity · Gemini |

Usar la pareja `(id, key)` como identidad de fila dentro del servidor configurado. Las altas, bajas, reordenaciones y cambios de alias se reflejan al recibir la siguiente respuesta válida. Ignorar proveedores, campos y ventanas desconocidas. Si llega una versión incompatible, detener el cálculo y pedir actualizar. Aceptar fechas ISO 8601 con o sin fracciones. Validar `intervalSeconds` entre 300 y 86 400, como en el servidor. Rechazar identificadores duplicados, porcentajes fuera de rango y duraciones inválidas. Aislar una ventana dañada cuando se pueda identificar la fila afectada. Un estado desconocido o una fecha de lectura nula impiden considerar vigente una cuota.

### Una regla para todas las vistas

Ampliar [QuotaCore](../Sources/QuotaCore/Quota.swift) con la agregación de [pace.js](../Server/pace.js) y la política de vigencia de la web. Inyectar un mismo instante de evaluación para todas las cuentas. Convertir porcentajes a fracciones y minutos a segundos al entrar en el dominio.

- **Ideal** = tiempo hasta el reinicio dividido entre la duración de esa ventana. Cada cuenta sigue su propio ciclo, incluido Fable. **Margen** = disponible menos ideal, en puntos porcentuales. Dentro de ±5 puntos, incluidos ambos extremos, se muestra «A ritmo». Por encima, «Con margen». Por debajo, «Gasto alto». Cero disponible prima como «Agotada».
- **Precisión.** Las comparaciones actuales de Swift con fracciones binarias dan un resultado incorrecto en algunos límites. Comparar el margen en puntos con una tolerancia técnica de `1e-9` puntos alrededor de ±5 en ambos clientes. Reservar «0 %» para el cero exacto y mostrar «<1 %» cuando quede una fracción positiva inferior al 1 %. Aplicar la misma regla a las medias. Si el redondeo del margen oculta que supera el umbral, conservar la etiqueta de estado y mostrar más precisión en el detalle.
- **Media**. Si todas las cuentas del grupo tienen peso, dividir la suma de los porcentajes disponibles multiplicados por sus pesos entre la suma de los pesos. Si falta algún peso, usar la media simple para todo el grupo. La marca usa los mismos pesos sobre los ideales individuales. El servidor detecta el plan cuando está disponible y resuelve el peso de cada cuenta. «Abrir web» → «Ajustar pesos» permite cambiarlo o recuperar el valor predeterminado. Redondear únicamente al presentar. Se mantiene una media por límite. No sumar proveedores, mezclar Fable con Claude ni inventar un reinicio o fecha de agotamiento común.
- **Previsión por cuenta** = consumo medio desde el inicio del ciclo hasta `checkedAt`, extrapolado con `Quota.forecast`. Mostrar «Inicio de ciclo» hasta que hayan transcurrido 12 horas del ciclo al tomar la muestra. Después, «Duraría ≈ 1d 4h» o «Sobraría ≈ 18 %». Si la estimación de agotamiento ya pasó, «Podría agotarse pronto». Reservar «Agotada» para un cero comunicado.
- **Diferencias actuales a resolver en pruebas.** Swift descarta reinicios a más de un ciclo y la web limita su marca al 100 %. Para ese dato anómalo, mostrar «Revisar fecha» en ambos clientes, sin estimación. Swift corta la previsión a los 30 minutos por defecto. Pasarle el límite de dos intervalos del servidor para igualar la web. Comprobar la vigencia y el cero confirmado antes de llamar a `target` y `pace`. Los ajustes de paridad con la web se implementarán y probarán en la entrega 2.

## 3. Qué ocurre cuando faltan datos

| Situación | Respuesta de la interfaz |
| --- | --- |
| Primera lectura pendiente o cuenta sin ventana | «Sin lectura» y guion. Mantener visibles las demás cuentas. |
| Falta Fable en una cuenta Claude | «Datos parciales» en Fable. La cuota general sigue disponible. Si ninguna cuenta ha comunicado Fable, mostrar «Fable sin lectura» en el panel y omitir el aviso en barra. Activar `?` si se pierde una lectura conocida o si solo una parte del grupo comunica Fable. El contrato v1 no distingue ausencia de acceso y fallo de esa ventana. |
| Reinicio ya pasado | Retirar el valor y mostrar «Esperando renovación». Si el servidor ya omitió esa ventana, reconocer el caso por la última fecha conocida de esa fila hasta recibir una nueva lectura de la cuenta posterior al reinicio. Sin evidencia previa, «Sin lectura». |
| Lectura vigente sin fecha de reinicio | Mostrar disponible. Si todos los porcentajes son válidos, conservar también su media. Omitir marca, diferencia y previsión afectadas. Un cero confirmado y vigente sigue indicando «Agotada» aunque se desconozca el reinicio. |
| `stale`, `unavailable`, fecha de lectura futura o antigüedad superior a dos intervalos | Indicar estado y hora por cuenta. Atenuar cualquier valor anterior, retirar ritmo y previsión actuales y marcar la media afectada como parcial. |
| Servidor inaccesible, espera agotada o error 5xx | Aviso global con hora de la copia local, «Reintentar» y ayuda para comprobar Tailscale. Mostrar los últimos datos como históricos. Sin copia, indicar «Sin conexión». |
| 403 del servidor y generación activos | «Acceso denegado. Comprueba tu identidad de Tailscale». Bloquear la lectura local según la regla de revocación, solicitar recarga del widget y ofrecer repetir la prueba. |
| Respuesta inválida o incompatible | Explicar el problema, conservar la copia válida con su fecha y permitir revisar el servidor. |

Una media parcial se representa con «—» y sin marca. No se recalcula usando solo las cuentas que respondieron. El último éxito de otra cuenta nunca rejuvenece la anterior. Al borrar una cuenta del servidor desaparecen sus valores y su fecha recordada.

## 4. Actualización y privacidad

**Mac.** Leer la copia local al arrancar y solicitar el estado del servidor. Repetir cada `intervalSeconds` en la barra, cada minuto con el panel visible y al volver del reposo. Al desplegar, consultar si ha pasado un minuto desde la última petición. Recalcular localmente las marcas al minuto y al vencer una ventana. Unificar peticiones simultáneas, aplicar 10 segundos de espera máxima y espaciar reintentos tras errores transitorios hasta 15 minutos. Actualizar manualmente solo vuelve a leer la instantánea. El NAS consulta a los proveedores cada cinco minutos por defecto.

**Widget.** La [frecuencia de WidgetKit](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date) depende de macOS. El intervalo entre recargas puede superar los diez minutos de vigencia habitual. Mostrar siempre la hora de referencia. El diseño debe seguir siendo útil si la app está cerrada.

1. Al crear la cronología, comprobar la autorización local y la generación de configuración. Si hay una copia vigente, usarla. En otro caso intentar una [consulta breve desde la extensión](https://developer.apple.com/documentation/widgetkit/making-network-requests-in-a-widget-extension). Ante un error temporal, permitir la vista histórica de la copia válida del mismo origen. Ante un 403, aplicar la revocación.
2. Preparar entradas locales para la pérdida de vigencia y los reinicios conocidos, incluida una última entrada sin datos al alcanzar las 24 horas. Separar las entradas unos cinco minutos como mínimo, agrupar eventos cercanos y adelantar la indicación conservadora si no hay espacio para una entrada intermedia. Solicitar otra cronología en unos 20 minutos o cerca del próximo reinicio. El sistema decide cuándo ejecutarla.
3. Al caducar una lectura por el paso del tiempo, congelar las barras y marcas individuales y la última media completa del grupo tal como estaban cuando el servidor generó la respuesta (`generatedAt`). Atenuarlas y rotular «Resumen de las 09:30». El detalle de cada cuenta indica su hora real de lectura (`checkedAt`). Así el widget mediano conserva información útil. Retirar diferencias, estimaciones, avisos actuales y cuentas atrás. No congelar una media que ya era parcial al recibirla. Si vence una ventana, se pierde una lectura en una nueva respuesta o cambia el grupo, retirar la media anterior y calcular de nuevo solo con el grupo completo. Nunca conservar la cuota de un ciclo terminado. Un clic abre el panel y solicita datos recientes.
4. Tras cambios relevantes de valor, estado, cuentas, visibilidad o reinicio, la app pide `WidgetCenter.reloadTimelines(ofKind:)`. Evitar peticiones por cada cambio del reloj. Verificar durante un día de uso real cuánto tiempo permanece el widget en modo histórico.

**Almacenamiento.** App y extensión usan [App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups) en el mismo Mac, App Sandbox y [conexiones salientes](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.network.client). Guardar exclusivamente la configuración, la última lectura normalizada y los metadatos mínimos para reconocer renovaciones, detectar si hubo Fable y resolver los enlaces locales. Eliminar datos de cuotas con más de 24 horas al siguiente acceso, midiendo desde `checkedAt` de cada cuenta aunque el servidor siga devolviendo la misma lectura. Conservar los ajustes por separado. Excluir la caché de las copias de seguridad. Coordinar escrituras entre procesos con [NSFileCoordinator](https://developer.apple.com/documentation/foundation/nsfilecoordinator), reemplazo atómico y comprobación del origen, generación de configuración y fecha antes de aceptar una respuesta.

**Revocación de acceso.** Un 403 del origen y generación activos tiene prioridad sobre cualquier copia o petición en curso. En una operación coordinada, incrementar la generación, marcar el acceso como bloqueado y borrar cuotas y enlaces compartidos. Descartar en memoria los resultados de la generación anterior, notificar al otro proceso y comprobar la generación antes de leer, escribir o presentar datos. Devolver una entrada de widget sin datos y pedir una recarga. WidgetKit puede tardar en retirar la vista ya dibujada. Solo una nueva prueba de conexión válida desbloquea el origen. Un fallo al probar otro servidor no invalida el actual.

Usar `URLSession` efímera sin cookies ni caché HTTP. La aplicación nunca genera cabeceras de identidad de Tailscale. Prescindir de telemetría y evitar URL, alias, identificadores y respuestas en registros. La galería y las pruebas solo usan datos inventados. Al ocultar los alias, sustituirlos por índices también en los textos accesibles del widget.

## 5. Arquitectura y entregas

| Componente propuesto | Responsabilidad |
| --- | --- |
| `QuotaCore` · paquete existente | Modelos independientes de la interfaz, validación temporal, medias, incidencias y previsión. Pruebas con reloj fijo. |
| `RitmoClient` · Swift Package | Contrato v1, transporte inyectable, copia compartida y control de concurrencia mediante un actor por proceso. |
| `RitmoUI` · SwiftUI | Barras, marcas, etiquetas, formato, accesibilidad y estados comunes con el futuro iPhone. |
| `RitmoMac` · aplicación Xcode | [NSStatusItem](https://developer.apple.com/documentation/appkit/nsstatusitem) con imagen dinámica y etiqueta accesible, [NSPopover](https://developer.apple.com/documentation/appkit/nspopover) con contenido SwiftUI, ajustes, rutas del widget y estado observable en el actor principal. Usar [LSUIElement](https://developer.apple.com/documentation/swiftui/menubarextra) para mantener el Dock despejado. |
| `RitmoWidgets` · extensión WidgetKit | Proveedor de cronologías, configuración por instancia y composiciones adaptativas. |

El futuro iPhone leerá el mismo servidor directamente, con su propia configuración y caché. Los paquetes compartidos deben seguir compilando para las versiones mínimas del [paquete actual](../Package.swift), macOS 14 e iOS 17. Mantener AppKit exclusivamente en el destino de Mac.

### Secuencia de implementación

| Entrega | Criterio para continuar |
| --- | --- |
| 1. Prueba nativa con datos ficticios | Abrir el panel desde la barra y el widget extragrande desde la galería. Validar espacio en portátil, App Group firmado y apertura con la app cerrada. |
| 2. Motor y cliente | Compartir casos JSON ficticios entre Swift y Node. Con un reloj fijo, ambos reproducen las cifras del esquema y los casos límite acordados. Probar 403, error de red y respuesta tardía de un servidor anterior. |
| 3. Primera versión de uso diario | Configurar el servidor, abrir al iniciar sesión, desplegar las cinco cuentas, consultar cada previsión y navegar solo con teclado. Agregar una sexta cuenta de prueba sin recompilar. |
| 4. Escritorio | Verificar tres tamaños, límites de espacio, cambios de privacidad y enlaces. Probar con y sin la app en marcha, sin red y durante el reinicio independiente de una sola cuota. |
| 5. Beta distribuible | Instalar en otro Mac, comprobar Tailscale, widgets, actualización de versión, desvinculación y ausencia de datos privados en el paquete. Documentar compilación e instalación. |

### Comprobaciones antes de la beta

| Escenario | Resultado esperado |
| --- | --- |
| Disponible e ideal de 35/40 y 40/35 | Ambos «A ritmo». Reproducir primero el fallo de Swift y corregirlo. Para 34,99/40 y 40,01/35 deben salir «Gasto alto» y «Con margen». |
| 0,2 % disponible y después cero sin reinicio | «<1 %» en la primera lectura. Solo la segunda, si sigue vigente, activa «Agotada». |
| Fable A agotada y Fable B al 98 % | Media del 49 %, ideal del 50 % y aviso en Claude. Al caducar el dato de A, la alerta pasa a `?`. Si se renueva A, se retiran sus barras antiguas y las medias afectadas. |
| Una hora sin recargas fuera del depurador | En la cronología simulada, el mediano conserva las medias históricas con su hora hasta que venza una ventana del grupo o se alcance el límite de conservación. En el escritorio real, registrar tiempos y demoras de [WidgetKit](https://developer.apple.com/documentation/widgetkit/timelineprovider). |
| Respuestas cruzadas de app y widget | Un 403 de la extensión seguido de un 200 antiguo de la app deja la caché vacía. Repetir invirtiendo procesos y orden. Una respuesta del origen anterior jamás altera el nuevo. |

Ejecutar `swift test` en la raíz, `npm test` desde `Server` y las pruebas de los destinos de Xcode. Cubrir ±5 puntos exactos, decimales antes del redondeo, cero y cien, inicio de ciclo, desfase de reloj, cambio de hora, muestras antiguas, Fable ausente o agotada, ventanas extrañas de Antigravity, alias largos, veinte cuentas y escrituras concurrentes. Revisar visualmente con VoiceOver, fondo claro y oscuro, cambio de monitor, suspensión y retorno. Medir con Instruments los despertares en reposo y comprobar que abrir el panel desde la caché no espera a la red.

**Distribución propuesta.** Código MIT y compilación local con identificadores de firma configurables. Para la beta pública, publicar en GitHub Releases una imagen de disco con la app y su extensión firmadas con Developer ID, Hardened Runtime y [notarización de Apple](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Verificar firma, ticket y Gatekeeper en una instalación limpia. En la primera entrega comprobar certificados y acceso de ambos destinos al [mismo contenedor compartido](https://developer.apple.com/documentation/xcode/accessing-app-group-containers), con un identificador de grupo autorizado para el equipo y los perfiles de firma que requiera. Probar lectura y escritura desde ambos procesos en una compilación instalada. El canal público queda condicionado a esa validación.

**Después de la primera versión.** Añadir evolución de cuota por cuenta desde `/v1/history`, avisos opcionales y el cliente de iPhone. El consumo de tokens requiere una fuente adicional verificable. Los porcentajes de cuota por sí solos no permiten calcularlo.
