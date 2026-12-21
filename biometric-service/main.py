"""
ERTAD Biometric Microservice
==========================

Internal InsightFace service handling normalized verification, image size/pixel
bounds, bearer token authentication, and objective sharpness/det quality metrics.
"""

from fastapi import Depends, FastAPI, HTTPException, Request
from pydantic import BaseModel, Field
import uvicorn
import base64
import binascii
import hmac
import io
import os
import time
from PIL import Image
from engine import BiometricEngine

MAX_B64_CHARS = 2_000_000
MAX_IMAGE_BYTES = 1_500_000
MAX_IMAGE_PIXELS = 4096 * 4096
Image.MAX_IMAGE_PIXELS = MAX_IMAGE_PIXELS

app = FastAPI(title="ERTAD Biometric Microservice", version="1.1.0")

print("Starting Biometric Engine...")
engine = BiometricEngine()
print("Biometric Engine Ready.")


def verify_service_token(request: Request) -> None:
    expected = (os.getenv("BIOMETRIC_SERVICE_TOKEN") or "").strip()
    allow_insecure_local = (os.getenv("BIOMETRIC_SERVICE_ALLOW_INSECURE_LOCAL") or "").lower() == "true"
    if not expected:
        if allow_insecure_local:
            return
        raise HTTPException(status_code=503, detail="Biometric service token not configured")

    auth_header = (request.headers.get("authorization") or "").strip()
    token_header = (request.headers.get("x-biometric-token") or "").strip()
    supplied = auth_header[7:].strip() if auth_header.lower().startswith("bearer ") else token_header
    if not supplied or not hmac.compare_digest(supplied, expected):
        raise HTTPException(status_code=401, detail="Unauthorized")


class VerificationRequest(BaseModel):
    image1_base64: str = Field(..., min_length=32, max_length=MAX_B64_CHARS)
    image2_base64: str = Field(..., min_length=32, max_length=MAX_B64_CHARS)


class NormalizationRequest(BaseModel):
    image1_base64: str = Field(..., min_length=32, max_length=MAX_B64_CHARS)
    image2_base64: str = Field(..., min_length=32, max_length=MAX_B64_CHARS)
    normalize: bool = True


def _decode_bounded_base64(b64str: str) -> bytes:
    cleaned = b64str.split(",", 1)[1] if "," in b64str else b64str
    try:
        raw = base64.b64decode(cleaned, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail="Invalid Base64 image")
    if len(raw) == 0 or len(raw) > MAX_IMAGE_BYTES:
        raise HTTPException(status_code=413, detail="Image payload exceeds size limit")
    return raw


def resize_image_if_needed(image_bytes: bytes, max_size: int = 640) -> bytes:
    try:
        with Image.open(io.BytesIO(image_bytes)) as img:
            if img.width * img.height > MAX_IMAGE_PIXELS:
                raise HTTPException(status_code=400, detail="Image dimensions exceed maximum allowed pixels")
            if max(img.size) > max_size:
                ratio = max_size / max(img.size)
                new_size = (max(1, int(img.width * ratio)), max(1, int(img.height * ratio)))
                resized = img.resize(new_size, Image.Resampling.LANCZOS)
                if resized.mode in ("RGBA", "P"):
                    resized = resized.convert("RGB")
                buffer = io.BytesIO()
                resized.save(buffer, format="JPEG", quality=90)
                return buffer.getvalue()
        return image_bytes
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=400, detail="Invalid or corrupt image payload")


@app.get("/health")
def health():
    return {"status": "ok", "service": "biometric-service"}


@app.post("/verify", dependencies=[Depends(verify_service_token)])
def verify_faces(data: VerificationRequest):
    start_time = time.time()
    try:
        img1_bytes = resize_image_if_needed(_decode_bounded_base64(data.image1_base64))
        img2_bytes = resize_image_if_needed(_decode_bounded_base64(data.image2_base64))
        result = engine.verify(img1_bytes, img2_bytes)
        result["latency_ms"] = int((time.time() - start_time) * 1000)
        return result
    except HTTPException:
        raise
    except Exception as e:
        print(f"Error processing verify: {type(e).__name__}")
        raise HTTPException(status_code=500, detail="Biometric verification failed")


@app.post("/verify-normalized", dependencies=[Depends(verify_service_token)])
def verify_normalized(data: NormalizationRequest):
    start_time = time.time()
    try:
        img1_bytes = resize_image_if_needed(_decode_bounded_base64(data.image1_base64))
        img2_bytes = resize_image_if_needed(_decode_bounded_base64(data.image2_base64))
        result = engine.verify(img1_bytes, img2_bytes)
        result["normalization"] = {
            "image1_quality": result.get("image1_quality", 0.0),
            "image2_quality": result.get("image2_quality", 0.0),
            "normalized": data.normalize,
        }
        result["latency_ms"] = int((time.time() - start_time) * 1000)
        return result
    except HTTPException:
        raise
    except Exception as e:
        print(f"Error processing verify-normalized: {type(e).__name__}")
        raise HTTPException(status_code=500, detail="Biometric verification failed")


if __name__ == "__main__":
    host = (os.getenv("BIOMETRIC_BIND_HOST") or "127.0.0.1").strip()
    port = int(os.getenv("BIOMETRIC_PORT") or "18000")
    uvicorn.run(app, host=host, port=port)
