# Propuesta: volver directo a la app desde 3buk.com (NO activado)

Hoy la vuelta es `tresbuk://…` desde `/pagamento-concluido`. Funciona, pero el teléfono puede preguntar
«¿Abrir en 3BUK?». Con enlaces universales (iOS) y App Links (Android), tocar un enlace
`https://www.3buk.com/pagamento-concluido…` abre la app sin preguntar; si no está instalada, abre la web.

Limitaciones: iOS abre la app cuando la persona **toca** un enlace; la redirección automática de Mercado Pago puede
quedarse en Safari. Por eso la página estática y su botón deben seguir existiendo.

## iOS
1. **Apple Developer** > Identifiers > `com.tresbuk.app`: activar la capacidad **Associated Domains**. Requiere rol de
   administrador y conocer el **Team ID** (secreto `APPLE_TEAM_ID`).
2. **Perfil de aprovisionamiento**: al activar la capacidad, los perfiles anteriores dejan de valer. El CI crea uno nuevo
   en cada compilación (`scripts/ios_signing.py`), pero hay que sumar ahí la capacidad `ASSOCIATED_DOMAINS`, igual que
   hoy se comprueba `PUSH_NOTIFICATIONS`.
3. `ios/App/App/App.entitlements`:
   ```xml
   <key>com.apple.developer.associated-domains</key>
   <array><string>applinks:www.3buk.com</string></array>
   ```
4. `public/.well-known/apple-app-site-association` (sin extensión, servido como `application/json`, sin redirecciones):
   ```json
   {"applinks":{"details":[{"appIDs":["<TEAM_ID>.com.tresbuk.app"],"components":[{"/":"/pagamento-concluido*"}]}]}}
   ```

## Android
1. `AndroidManifest.xml`, dentro de `MainActivity`:
   ```xml
   <intent-filter android:autoVerify="true">
     <action android:name="android.intent.action.VIEW" />
     <category android:name="android.intent.category.DEFAULT" />
     <category android:name="android.intent.category.BROWSABLE" />
     <data android:scheme="https" android:host="www.3buk.com" android:pathPrefix="/pagamento-concluido" />
   </intent-filter>
   ```
2. `public/.well-known/assetlinks.json` con `com.tresbuk.app` y las huellas SHA-256 de **cada** firma en uso: la clave de
   firma de Google Play (Play Console > Integridad de la app), la de subida y, para los APK de prueba, la de depuración.

## Común
- `vercel.json`: cabecera `Content-Type: application/json` para `/.well-known/apple-app-site-association`. Los archivos
  de `public/` tienen prioridad sobre la reescritura general y el service worker ya excluye `/.well-known/`.
- `NativeDeepLinks.tsx`: aceptar también `https://www.3buk.com/pagamento-concluido` y llevarlo a `/app/perfil/saldo` o,
  con `tipo=fotos`, a `/app/fotos/minhas`.
- **No** incluir `/comprar-fotos`: la app abre esa página en el navegador y con el enlace volvería a la app.
- Recompilar Android e iOS.
