# Rommy 500 — Multijugador LAN entre varios dispositivos

Esta guía corresponde a la copia `Rummy500-frontend` y deja funcionando el flujo
de **crear sala** y **unirse a sala** entre una PC y otros equipos o teléfonos en
la misma red Wi-Fi.

## 1. Arrancar el servidor en la PC

Desde la raíz de `Rummy500-frontend`:

```powershell
powershell -ExecutionPolicy Bypass -File .\iniciar_servidor.ps1
```

El script:

- crea `server/.venv` si no existe,
- instala `server/requirements.txt`,
- crea la regla de firewall `Rommy500 LAN 8765` si tiene permisos,
- muestra la IP LAN y la URL que deben usar los demás dispositivos.

Salida esperada:

```text
IP LAN de esta PC : 192.168.0.140
URL para clientes : ws://192.168.0.140:8765/ws
```

También se puede arrancar manualmente:

```powershell
cd server
.\.venv\Scripts\python.exe scripts\run_dev.py
```

## 2. Abrir el juego en cada dispositivo

PC (Godot 4.7):

1. Abrir `project.godot` con Godot 4.7.x.
2. Ejecutar con **F5**.
3. Entrar a **JUGAR → Crear sala** o **Unirse a sala**.
4. En **Servidor**, escribir la URL LAN que mostró el servidor.

Android:

1. Instalar el APK `build/Rommy500-debug.apk` (paquete `com.rommy500.game`).
2. Entrar a **JUGAR → Crear sala** o **Unirse a sala**.
3. Escribir la IP LAN de la PC, por ejemplo `192.168.0.140`.
   El juego agrega automáticamente `:8765/ws`.
4. No usar `127.0.0.1` en el teléfono: esa dirección apunta al propio teléfono.

## 3. Crear y unirse

1. El anfitrión presiona **CONECTAR** y luego **CREAR SALA**.
2. Aparece un código de 6 caracteres, por ejemplo `NR4PY2`.
3. El otro dispositivo presiona **CONECTAR**, escribe ese código y presiona **UNIRSE**.
4. Ambos aparecen en la lista de jugadores.
5. Cada jugador presiona **LISTO**.
6. El host presiona **INICIAR**.

El lobby, las salas, los códigos, la lista de jugadores y el inicio ya viajan por
WebSocket. El servidor responde `WAITING_ENGINE` al iniciar porque el motor
autoritativo de la mesa LAN es la siguiente fase (la partida local sí es jugable).

## 4. Comprobaciones rápidas

Desde la PC, con el servidor encendido:

```powershell
Test-NetConnection 192.168.0.140 -Port 8765
```

Debe devolver `TcpTestSucceeded : True`.

Si un dispositivo no conecta:

1. Verificar que el servidor siga encendido.
2. Verificar que ambos dispositivos estén en la misma Wi-Fi.
3. Verificar la IP con `ipconfig` (puede cambiar al cambiar de red).
4. Permitir el puerto TCP 8765 en el firewall.
5. Evitar redes de invitados o routers con aislamiento de clientes.

## 5. Pruebas automáticas

Con el servidor encendido:

```powershell
godot --headless --path . -s res://tests/network_url_tests.gd
godot --headless --path . -s res://tests/network_smoke.gd
```

Para probar la ruta LAN real (no loopback):

```powershell
$env:ROMMY_WS_URL="ws://192.168.0.140:8765/ws"
godot --headless --path . -s res://tests/network_smoke.gd
```

La prueba crea una sala, conecta un segundo cliente, ambos se marcan listos y el
host inicia la partida.
