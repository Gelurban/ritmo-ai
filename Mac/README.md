# Ritmo para macOS

Consulta la [guía de compilación, instalación y pruebas](../Docs/macos-build-install.md) para generar la beta local, verificar el App Group, renderizar las vistas y preparar la notarización. Se necesitan macOS 14 o posterior y Xcode con Swift 6. XcodeGen regenera el proyecto desde `project.yml` si está instalado.

## DMG local

Desde la raíz del repositorio, con Python 3 y Node.js 22.16 o posterior, ejecuta `Scripts/package-macos.sh --unsigned`. El script ejecuta las pruebas, compila Release, audita las fuentes y la app y verifica el montaje. Deja `Ritmo.app`, `Ritmo.dmg` y `Ritmo.dmg.sha256` en `dist/`. Con la firma configurada, omite `--unsigned`. Solo `--notarize-profile` envía el DMG a Apple.

Los siguientes comandos de desarrollo se ejecutan desde `Mac/`.

## Uso local sin firma

```sh
xcodegen generate
xcodebuild -project Ritmo.xcodeproj -scheme RitmoMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Ritmo.xcodeproj -scheme RitmoMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
```

En el primer inicio puedes probar el origen HTTPS de Ritmo Server o abrir la demostración con las lecturas ficticias de las 09:30. Con permiso de grupo, la app y el widget leen el mismo contenedor. Sin él, la app guarda la configuración y la caché en Application Support y avisa en Ajustes. Las pruebas utilizan directorios temporales independientes.

Con el panel abierto, ⌘R consulta el servidor y ⌘, abre Ajustes. Tab y Mayús-Tab recorren las cuentas. Retorno o Espacio despliegan el detalle y Escape lo repliega. Para volver a la demostración desde un servidor activo, Ajustes elimina la conexión y la copia local. Para reconectar hay que probar el origen de nuevo.

## Validación con firma

1. Copia `Config/Local.xcconfig.example` a `Config/Local.xcconfig`. El archivo local está excluido de Git. Descomenta las tres variables y sustituye los marcadores por el equipo de desarrollo, un prefijo de identificadores propio y el identificador de un App Group autorizado para ambos productos.
2. Comprueba en Xcode que la app y la extensión tienen acceso al mismo grupo. En Debug los identificadores terminan en `.debug.mac` y `.debug.mac.widgets`. Si usas perfiles explícitos, configura los de Debug para esos identificadores. Conserva los valores privados únicamente en la configuración local. Si cambias el proyecto, edita `project.yml` y regenera.
3. Con las identidades y perfiles instalados, compila con firma.

```sh
xcodegen generate
xcodebuild -project Ritmo.xcodeproj -scheme RitmoMac -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=YES build
```

Abre la app recién compilada y añade Ritmo Debug desde «Editar widgets» en el escritorio. Comprueba que la demostración se identifica como tal en ambos destinos. Al conectar un servidor, el widget debe mostrar índices de cuenta. Activa «Mostrar alias en widgets» en Ajustes y comprueba la siguiente actualización. Al desvincular, verifica que el widget vuelve a pedir una conexión. WidgetKit decide cuándo aplicar la recarga solicitada por la app.
