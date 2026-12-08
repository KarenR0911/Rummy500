"""Módulo de autenticación y hasheo criptográfico de contraseñas con Argon2id.

Provee hasheo y verificación síncronos y asíncronos (asyncio.to_thread) sobre la
llave 'password' para proteger salas privadas sin bloquear el Event Loop.
"""

import asyncio
from collections.abc import Mapping
from typing import Any, Final

from argon2 import PasswordHasher, Type
from argon2.exceptions import InvalidHashError, VerificationError, VerifyMismatchError

from rommy.net.errors import INVALID_PAYLOAD, WRONG_PASSWORD, AuthError

# ============================================================================
# CONSTANTES ESTRICTAS DE CONFIGURACIÓN Y RESPUESTAS DE ERROR
# ============================================================================

# Llave objetivo de credenciales
PASSWORD_KEY: Final[str] = "password"

# Parámetros recomendados por OWASP para Argon2id
ARGON2_TIME_COST: Final[int] = 3
ARGON2_MEMORY_COST_KIB: Final[int] = 65536  # 64 MiB
ARGON2_PARALLELISM: Final[int] = 4
ARGON2_HASH_LEN: Final[int] = 32
ARGON2_SALT_LEN: Final[int] = 16

# Constantes de mensajes de error
ERR_INVALID_PAYLOAD_TYPE: Final[str] = (
    "El conjunto de datos de credenciales debe ser un diccionario válido."
)
ERR_MISSING_PASSWORD_KEY: Final[str] = (
    "Falta la llave obligatoria 'password' en las credenciales proporcionadas."
)
ERR_INVALID_PASSWORD_VALUE: Final[str] = (
    "El valor de 'password' debe ser una cadena de texto no vacía."
)
ERR_INVALID_HASH_FORMAT: Final[str] = (
    "El hash de contraseña almacenado es inválido o está corrupto."
)
ERR_INVALID_CREDENTIALS: Final[str] = (
    "Credenciales inválidas: la contraseña proporcionada no es correcta."
)
ERR_HASHING_FAILURE: Final[str] = (
    "Error interno al verificar o procesar el hash criptográfico."
)

# Instancia configurada con Argon2id (resistente a ataques GPU/ASIC y side-channel)
password_hasher: Final[PasswordHasher] = PasswordHasher(
    time_cost=ARGON2_TIME_COST,
    memory_cost=ARGON2_MEMORY_COST_KIB,
    parallelism=ARGON2_PARALLELISM,
    hash_len=ARGON2_HASH_LEN,
    salt_len=ARGON2_SALT_LEN,
    type=Type.ID,
)


def _validate_plain_password(password: Any) -> str:
    """Valida que la contraseña sea un string no vacío."""
    if not isinstance(password, str) or not password.strip():
        raise AuthError(WRONG_PASSWORD, ERR_INVALID_PASSWORD_VALUE)
    return password


def hash_password(password: str) -> str:
    """Genera un hash criptográfico Argon2id con sal aleatoria única."""
    valid_password = _validate_plain_password(password)
    return password_hasher.hash(valid_password)


def verify_password(plain_password: str, hashed_password: str) -> bool:
    """Compara en tiempo constante una contraseña en texto claro contra su hash Argon2id."""
    if not isinstance(plain_password, str) or not plain_password:
        return False

    if not isinstance(hashed_password, str) or not hashed_password.strip():
        raise AuthError(INVALID_PAYLOAD, ERR_INVALID_HASH_FORMAT)

    try:
        return password_hasher.verify(hashed_password, plain_password)
    except VerifyMismatchError:
        return False
    except InvalidHashError as exc:
        raise AuthError(INVALID_PAYLOAD, ERR_INVALID_HASH_FORMAT) from exc
    except VerificationError as exc:
        raise AuthError(INVALID_PAYLOAD, ERR_HASHING_FAILURE) from exc


async def hash_password_async(password: str) -> str:
    """Ejecuta hash_password en un hilo para no bloquear el Event Loop de FastAPI."""
    return await asyncio.to_thread(hash_password, password)


async def verify_password_async(plain_password: str | None, hashed_password: str) -> bool:
    """Ejecuta verify_password en un hilo para no bloquear el Event Loop de FastAPI."""
    if not isinstance(plain_password, str) or not plain_password:
        return False
    return await asyncio.to_thread(verify_password, plain_password, hashed_password)


def hash_payload_password(payload: Mapping[str, Any]) -> dict[str, Any]:
    """Aplica el hash criptográfico únicamente a la llave ``password`` del diccionario."""
    if not isinstance(payload, Mapping):
        raise AuthError(INVALID_PAYLOAD, ERR_INVALID_PAYLOAD_TYPE)

    if PASSWORD_KEY not in payload:
        raise AuthError(INVALID_PAYLOAD, ERR_MISSING_PASSWORD_KEY)

    secured_payload = dict(payload)
    secured_payload[PASSWORD_KEY] = hash_password(secured_payload[PASSWORD_KEY])
    return secured_payload


def authenticate_payload(payload: Mapping[str, Any], stored_password_hash: str) -> bool:
    """Verifica la llave ``password`` de un diccionario contra un hash almacenado."""
    if not isinstance(payload, Mapping):
        raise AuthError(INVALID_PAYLOAD, ERR_INVALID_PAYLOAD_TYPE)

    if PASSWORD_KEY not in payload:
        raise AuthError(WRONG_PASSWORD, ERR_MISSING_PASSWORD_KEY)

    if not verify_password(payload[PASSWORD_KEY], stored_password_hash):
        raise AuthError(WRONG_PASSWORD, ERR_INVALID_CREDENTIALS)

    return True


def needs_rehash(hashed_password: str) -> bool:
    """Indica si un hash válido debe regenerarse tras actualizar parámetros de seguridad."""
    if not isinstance(hashed_password, str) or not hashed_password.strip():
        raise AuthError(INVALID_PAYLOAD, ERR_INVALID_HASH_FORMAT)
    try:
        return password_hasher.check_needs_rehash(hashed_password)
    except InvalidHashError as exc:
        raise AuthError(INVALID_PAYLOAD, ERR_INVALID_HASH_FORMAT) from exc
