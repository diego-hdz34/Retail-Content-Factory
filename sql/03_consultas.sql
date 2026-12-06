-- Consultas usadas por el canal WhatsApp

-- 1) WA-Entrada · ¿el remitente está autorizado?
SELECT orq.fn_numero_autorizado($1) AS autorizado;

-- 2) WA-Entrada · registrar el mensaje (idempotencia F9; función de Mirko)
SELECT * FROM orq.fn_registrar_mensaje($1, $2, $3, $4::timestamptz);

-- 3) WA-Entrada · mensaje no textual
UPDATE orq.ejecuciones SET estado = 'esperando_aclaracion' WHERE execution_id = $1 RETURNING execution_id;

-- 4) WA-Salida · registrar cada mensaje enviado al usuario
INSERT INTO orq.mensajes_salientes (execution_id, destinatario, tipo, texto, wa_message_id)
VALUES ($1, $2, $3, $4, $5)
RETURNING id, execution_id, tipo, wa_message_id;

-- Verificación manual
SELECT orq.fn_reconstruir_ejecucion('EXE-0006');            -- ejecución completa con mensajes al usuario
SELECT wa_message_id, veces_recibido FROM orq.mensajes_procesados
 ORDER BY registrado_en DESC LIMIT 5;                         -- duplicados descartados (F9)
