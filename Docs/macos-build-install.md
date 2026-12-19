# Ritmo para Mac · Beta local

La v1 se puede compilar y empaquetar localmente. La distribución pública queda pendiente de la firma Developer ID y de las pruebas en otro Mac. Todos los comandos parten de la raíz del repositorio.

## Requisitos y componentes

Usa macOS 14 o posterior, Xcode con Swift 6 y el SDK de iOS, Git, Python 3 y Node.js 22.16 o posterior. Instala las dependencias del [servidor](../Server/README.md) para probarlo. XcodeGen es necesario para regenerar el proyecto después de cambiar [project.yml](../Mac/project.yml). El empaquetador lo usa si está disponible.

- [QuotaCore](../Sources/QuotaCore) calcula la vigencia, las medias, el ritmo y la previsión. [RitmoClient](../Sources/RitmoClient) valida el contrato v1, consulta el servidor y coordina la caché y la revocación. [RitmoUI](../Sources/RitmoUI) comparte vistas SwiftUI, formato y accesibilidad. Los tres módulos admiten macOS 14 e iOS 17.
- [RitmoMac](../Mac/RitmoMac) instala el botón de barra y el panel con AppKit. Integra [RitmoWidgets](../Mac/RitmoWidgets) en `Contents/PlugIns/RitmoWidgets.appex`. La extensión usa WidgetKit y permite filtrar por proveedor.

## Pruebas y revisión visual

Usa Debug para las pruebas locales. Xcode puede registrar la extensión de la carpeta de compilación en macOS, incluso al ejecutar las pruebas sin firma. Para que el widget de escritorio siga asociado a la app instalada, mantén separados los identificadores y enlaces de ambas configuraciones.

| Configuración | App | Widget | Enlaces |
| --- | --- | --- | --- |
| Debug (Ritmo Debug) | `<prefijo>.debug.mac` | `<prefijo>.debug.mac.widgets` | `ritmo-debug://` |
| Release (Ritmo) | `<prefijo>.mac` | `<prefijo>.mac.widgets` | `ritmo://` |

Si un widget deja de actualizarse después de compilar, comprueba la ruta con `pluginkit -mAvv -i "<prefijo>.mac.widgets"`. La copia instalada debe apuntar a `/Applications/Ritmo.app/Contents/PlugIns/RitmoWidgets.appex`. Sustituye `<prefijo>` por el valor de `RITMO_BUNDLE_ID_PREFIX`.

```sh
swift test
(cd Server && npm test)
(cd Mac && xcodegen generate)  # si se usa XcodeGen
xcodebuild -project Mac/Ritmo.xcodeproj -scheme RitmoMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
xcodebuild -scheme QuotaCore-Package -destination 'generic/platform=iOS Simulator' IPHONEOS_DEPLOYMENT_TARGET=17.0 CODE_SIGNING_ALLOWED=NO build
Scripts/verify-privacy.sh
```

Para generar las nueve imágenes fuera del repositorio, Xcode transmite la variable al proceso de pruebas quitando el prefijo `TEST_RUNNER_`.

```sh
TEST_RUNNER_RITMO_RENDER_SNAPSHOTS_DIR=/tmp/ritmo-visual \
  xcodebuild -project Mac/Ritmo.xcodeproj -scheme RitmoMac -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO test -only-testing:RitmoMacTests/RenderSnapshotsTests
```

El test usa las siete lecturas ficticias de las 09:30 y dibuja las vistas nativas fuera de pantalla. Revisa las cuatro variantes de barra, el resumen, el detalle y los tres tamaños de widget. Claude debe indicar 63 % con aviso por Fable A agotada. Fable B conserva el 98 % y la media es 49 %. Los fondos y márgenes de escritorio se simulan. Comprueba también el resultado en WidgetKit.

## Compilar e instalar

```sh
Scripts/package-macos.sh --unsigned
Scripts/verify-privacy.sh dist/Ritmo.app
(cd dist && shasum -a 256 -c Ritmo.dmg.sha256)
open dist/Ritmo.dmg
```

El script ejecuta las pruebas de Swift, Node y macOS, regenera `Mac/Ritmo.xcodeproj` si XcodeGen está instalado, compila Release y comprueba la extensión, la privacidad y el montaje. Usa `--output /tmp/ritmo-dist` para cambiar el destino o `--skip-tests` si ya has ejecutado las pruebas. La auditoría busca patrones de secretos, correos, dominios `.ts.net` e IPs CGNAT de Tailscale (RFC 6598) en archivos visibles para Git y, con el argumento opcional, en el paquete completo. También rechaza archivos de perfiles y caché y rutas locales de compilación en los binarios. El empaquetador omite los símbolos de depuración de Release para que esas rutas no se distribuyan. Los ejemplos usan únicamente dominios `.invalid`. Revisa manualmente los recursos antes de distribuir.

Arrastra Ritmo a Aplicaciones, expulsa la imagen y abre `/Applications/Ritmo.app`. Para probar sin instalar, abre `dist/Ritmo.app` en el Mac de compilación. Sin firma, usa «Probar con datos ficticios». Ajustes avisa del almacenamiento local en Application Support. Esta variante lleva solo firma ad hoc sin entitlements ni App Sandbox: sirve para desarrollo local, **no** habilita la extensión de widgets en WidgetKit y no acredita acceso al App Group ni aceptación por Gatekeeper.

## Firma, conexión y actualización

1. Copia `Mac/Config/Local.xcconfig.example` a `Mac/Config/Local.xcconfig`, excluido de Git. Descomenta y completa las tres variables con tu equipo, prefijo de bundle y App Group. También puedes exportar `RITMO_TEAM_ID`, `RITMO_APP_GROUP` y, para sustituir el prefijo predeterminado, `RITMO_BUNDLE_ID_PREFIX`.
2. Autoriza el mismo grupo para los identificadores terminados en `.mac` y `.mac.widgets`. Instala la identidad y los perfiles correspondientes en Xcode. Ejecuta `Scripts/package-macos.sh` y repite la verificación del SHA-256 y la instalación. El script comprueba la firma, el equipo común, Hardened Runtime, el grupo, App Sandbox y conexiones salientes en ambos productos. Ten en cuenta que un `.dmg` firmado con certificado de desarrollo incluye `Contents/embedded.provisionprofile` (con nombres y UDID de tus dispositivos) y es solo para tus propios Mac, nunca para distribución pública.
3. Con Tailscale conectado y la identidad autorizada en [Ritmo Server](../Server/README.md), introduce solamente el origen HTTPS de Tailscale Serve, con puerto si procede. Pulsa «Probar conexión», revisa las cuentas y elige «Guardar y abrir el resumen». Se valida `GET /v1/quotas`. Las sesiones de los proveedores permanecen en el servidor.
4. Comprueba en Ajustes que no aparece el aviso de almacenamiento local. Haz clic secundario en el escritorio, selecciona «Editar widgets», busca Ritmo y añade los tres tamaños. Comprueba que se muestran índices. Activa «Mostrar alias en widgets» con cuentas de prueba y verifica el cambio tras la recarga. Desactívalo después.
5. Cierra la app con ⌘Q y espera a que el widget actualice una lectura. Sin red, vuelve a abrir la app y comprueba que muestra como histórica la copia escrita por la extensión. Restablece la red y prueba los enlaces de cuenta con la app abierta y cerrada. macOS decide cuándo recargar.
6. Incrementa `CURRENT_PROJECT_VERSION` y, para otra versión, `MARKETING_VERSION` en [Base.xcconfig](../Mac/Config/Base.xcconfig). Conserva los identificadores, grupo y equipo. Recompila, sal de Ritmo, reemplaza la app en Aplicaciones y verifica versión, conexión, preferencias y widgets.
7. En Ajustes pulsa «Desvincular». Comprueba que se eliminan el origen, las cuotas y los enlaces, que un enlace antiguo abre el resumen y que el widget vuelve a pedir conexión al recargarse. Reconectar exige otra prueba válida.

## Antes de una beta pública

Configura **Developer ID Application** y perfiles compatibles para ambos destinos en Release indicando `RITMO_APP_PROVISIONING_PROFILE` y `RITMO_WIDGET_PROVISIONING_PROFILE` en `Mac/Config/Local.xcconfig` (o como variables de entorno), o bien usa un App Group con prefijo de equipo si tu perfil lo admite. Guarda las credenciales de notarización en el llavero con `xcrun notarytool store-credentials`. Solo el siguiente modo envía el DMG a Apple. Ningún modo publica una versión.

```sh
Scripts/package-macos.sh --notarize-profile "$PERFIL_LLAVERO"
```

El script firma la imagen, espera la aceptación con `notarytool submit --wait`, grapa y valida el ticket con `stapler staple` y `stapler validate`, evalúa el DMG y la app montada con `spctl` y calcula el SHA-256 final. En un Mac limpio, conserva la cuarentena de descarga. Ejecuta las comprobaciones desde la carpeta que contiene la imagen y su suma de verificación.

```sh
shasum -a 256 -c Ritmo.dmg.sha256
xcrun stapler validate Ritmo.dmg
spctl --assess --type open --context context:primary-signature Ritmo.dmg
# Instala la app desde la imagen y expúlsala.
codesign --verify --deep --strict /Applications/Ritmo.app
spctl --assess --type execute /Applications/Ritmo.app
```

### Comprobaciones manuales pendientes

- [ ] Segundo Mac con instalación limpia, Gatekeeper, Tailscale, App Group en ambos sentidos, actualización y desvinculación.
- [ ] VoiceOver, Tab, Mayús-Tab, Retorno, Espacio y Escape. Revisar foco, mayor contraste y texto ampliado.
- [ ] Barra normal y compacta con fondos claro y oscuro, notch, cambio de monitor y reapertura desde Finder.
- [ ] Widgets en color y vibrante, enlaces y alias ocultos también en VoiceOver. Registrar durante un día sin depurador las demoras y el tiempo en modo histórico.
- [ ] Suspensión y retorno, panel inmediato desde caché, red caída, renovación de una sola cuota y revocación 403 sin recuperar datos anteriores.
- [ ] Medir con Instruments los despertares en reposo con el panel cerrado.
