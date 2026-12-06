# Retail Content Factory · Agente Orquestador (`AG-ORQ`)

**Retail Content Factory** es una plataforma tecnológica de automatización multi-agente diseñada para gestionar, validar, orquestar y generar contenido comercial y promocional para el sector retail a través de **WhatsApp Business Cloud API**, **n8n** y **Supabase**.

---

## 1. ¿Qué hace el Agente Orquestador (`AG-ORQ`)?

El **Agente Orquestador (`AG-ORQ`)** actúa como el cerebro central de atención, control y coordinación del ecosistema. Su función es recibir solicitudes en lenguaje natural desde WhatsApp, validarlas, despacharlas secuencialmente a los agentes especializados registrados en base de datos y consolidar una respuesta ejecutiva para el usuario.

### Flujo operativo extremo a extremo
1. **Recepción y Control de Acceso (`WA-Entrada`):**
   * Escucha eventos entrantes desde **WhatsApp Cloud API** mediante webhook HTTPS.
   * Normaliza el mensaje, descarta notificaciones de estado y verifica que el número remitente esté habilitado en `orq.numeros_autorizados`.
   * Garantiza idempotencia mediante `orq.fn_registrar_mensaje` y envía acuse de recibo inmediato al usuario.
2. **Análisis Semántico y Guardrail (`ORQ-IA-Parser-Guardrail`):**
   * Aplica filtros léxicos determinísticos (longitud mínima/máxima, prevención de inyección de prompts y SQL).
   * Clasifica la intención comercial con IA (Gemini), extrae variables clave (`objetivo_comercial`, `producto_o_categoria`, `oferta_o_descuento`, `vigencia`, `canales_sugeridos`) y estructura el objeto `parsed_request`.
3. **Orquestación Dinámica de Agentes (`AG-ORQ-Main`):**
   * Consulta en **Supabase** (`orq.agentes`) los sub-agentes activos ordenados por `orden_paso`.
   * Invoca cada agente vía HTTP `POST` bajo un contrato estándar y registra cada resultado o incidencia en `orq.traza_pasos`.
4. **Redacción de Cierre y Entrega (`ORQ-IA-Redactor-Cierre` + `WA-Salida`):**
   * Consolida las salidas de todos los agentes ejecutados y redacta un resumen claro formateado para WhatsApp.
   * Actualiza el estado de la ejecución en `orq.ejecuciones` y envía el mensaje final al usuario a través de `WA-Salida`.

---

## 2. Arquitectura de Workflows en n8n

| Workflow | Función principal |
| :--- | :--- |
| **`WA-Entrada · Canal WhatsApp (AG-ORQ)`** | Webhook de entrada, validación de remitente autorizado, idempotencia y disparo del motor. |
| **`AG-ORQ-Main`** | Orquestador principal: coordina guardrails, consulta `orq.agentes`, ejecuta pasos y registra trazabilidad. |
| **`ORQ-IA-Parser-Guardrail`** | Validación de seguridad y extracción estructurada (`parsed_request`) de la solicitud del usuario. |
| **`ORQ-IA-Redactor-Cierre`** | Consolidación de resultados de los agentes y redacción del mensaje final para WhatsApp. |
| **`WA-Salida · Mensajes al usuario (AG-ORQ)`** | Canal centralizado de envío de mensajes salientes y auditoría en `orq.mensajes_salientes`. |

---

## 3. Requisitos para Integrar Nuevos Agentes

El diseño de `AG-ORQ` es extensible: para incorporar un nuevo agente especialista (por ejemplo, generación de copy, diseño de piezas, análisis de inventario o precios) **no es necesario modificar el flujo principal**, basta con cumplir el siguiente contrato técnico y registrarlo en Supabase:

### A. Contrato HTTP de Entrada (`POST`)
El agente debe exponer un endpoint HTTP `POST` capaz de recibir el siguiente payload JSON:

```json
{
  "execution_id": "EXE-2026-0001",
  "business_profile_id": "BP-001",
  "contract_version": "1.0",
  "texto_original": "Crea una promo de fin de semana con 20% de descuento en calzado deportivo",
  "parsed_request": {
    "valido": true,
    "intencion": "crear_campana_promocional",
    "objetivo_comercial": "Promoción de fin de semana en calzado deportivo",
    "producto_o_categoria": "Calzado deportivo",
    "oferta_o_descuento": "20%",
    "vigencia": "Fin de semana",
    "canales_sugeridos": ["whatsapp", "instagram"],
    "tono": "comercial_persuasivo",
    "business_profile_id": "BP-001"
  }
}
```

### B. Contrato HTTP de Salida
* Debe responder con código HTTP `200 OK` dentro del tiempo configurado en `timeout_ms` (por defecto `30000 ms`).
* Debe devolver un objeto JSON estructurado con el resultado producido por el agente (este objeto será almacenado en `orq.traza_pasos` y entregado al `ORQ-IA-Redactor-Cierre` para la síntesis final).

### C. Registro en Base de Datos (`orq.agentes`)
Una vez desplegado el endpoint del nuevo agente, regístralo en la tabla `orq.agentes` de Supabase con `estado = 'activo'` y su número de secuencia en `orden_paso`:

```sql
INSERT INTO orq.agentes (
  agent_id,
  nombre,
  equipo,
  orden_paso,
  endpoint_invoke,
  endpoint_health,
  version,
  contract_version,
  estado,
  timeout_ms,
  max_reintentos
) VALUES (
  'AG-COPY-01',
  'Generador de Copy Retail',
  'Contenido',
  1,
  'https://tu-endpoint-agente/invoke',
  'https://tu-endpoint-agente/health',
  '1.0.0',
  '1.0',
  'activo',
  30000,
  2
);
```

---

## 4. Guía de Configuración y Credenciales en n8n

> **Nota de seguridad:** Por buenas prácticas al mantener este repositorio público para la verificación de Meta, los tokens y contraseñas se representan con marcadores (`<...>`). Nunca subas tokens activos ni claves secretas al repositorio.

### 4.1. Credenciales requeridas en n8n (`Credentials`)

| Nombre exacto en n8n | Tipo de credencial | Parámetros de configuración |
| :--- | :--- | :--- |
| **`WhatsApp AG-ORQ`** | *WhatsApp Business Cloud API* | • **Access Token:** `<TOKEN_DE_ACCESO_META>`<br>• **Business Account ID (WABA ID):** `1619513172789448` |
| **`WhatsApp Trigger AG-ORQ`** | *WhatsApp OAuth API* | • **Client ID (App ID):** `116930276880383`<br>• **Client Secret:** `<CLAVE_SECRETA_APP_32_CARACTERES>` |
| **`SUPABASE-ORQ`** | *Postgres* | • **Host:** `aws-2-us-east-1.pooler.supabase.com`<br>• **Database:** `postgres`<br>• **User:** `postgres.uihpoocrsaujloxypwzj`<br>• **Password:** `<PASSWORD_BASE_DE_DATOS_SUPABASE>`<br>• **Port:** `5432` *(Session)* / `6543` *(Transaction)*<br>• **SSL:** `Require` |

### 4.2. Identificadores y Parámetros de Infraestructura

* **Meta Business Portfolio:** `Retail Content Factory` (ID: `2179974799579309`)
* **Meta App:** `Agente Orquestador` (App ID: `116930276880383`)
* **Phone Number ID (`Enviar WhatsApp` en `WA-Salida`):** `1565959259924208`
* **Número de prueba WhatsApp:** `+1 555-139-9265`
* **Variable de entorno IA (opcional):** `GEMINI_API_KEY=<TU_API_KEY_DE_GOOGLE_AI_STUDIO>`

### 4.3. Despliegue Local con Docker y Túnel HTTPS (Pinggy)

1. **Levantar túnel HTTPS hacia el puerto `5678`:**
   ```bash
   ssh -p 443 -R0:localhost:5678 -o StrictHostKeyChecking=no -o ServerAliveInterval=30 a.pinggy.io
   ```
2. **Ejecutar n8n con volumen persistente y `WEBHOOK_URL`:**
   ```bash
   docker run -d --name n8n \
     -p 5678:5678 \
     -e WEBHOOK_URL="https://<TU-SUBDOMINIO>.run.pinggy-free.link/" \
     -e GEMINI_API_KEY="<TU_GEMINI_API_KEY>" \
     -v n8n_data:/home/node/.n8n \
     n8nio/n8n:latest
   ```
3. **Orden de publicación en n8n:**
   1. `WA-Salida · Mensajes al usuario (AG-ORQ)`
   2. `ORQ-IA-Parser-Guardrail` y `ORQ-IA-Redactor-Cierre`
   3. `AG-ORQ-Main`
   4. `WA-Entrada · Canal WhatsApp (AG-ORQ)`