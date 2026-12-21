import os
from pydantic_settings import BaseSettings

class Settings(BaseSettings):
    # Gateway Settings
    PORT: int = 18080
    HOST: str = "127.0.0.1"
    
    # Target Backend
    BACKEND_URL: str = os.getenv("BACKEND_URL", "http://localhost:13000")
    
    # Redis Integration
    # Explicit credentials are required; do not connect to another project's Redis.
    REDIS_URL: str

    # Comma-separated proxy CIDRs whose forwarding headers may be trusted.
    # Empty by default: direct clients cannot spoof their source address.
    TRUSTED_PROXY_CIDRS: str = os.getenv("TRUSTED_PROXY_CIDRS", "")
    
    # AI/Heuristic Settings
    BASE_LATENCY_THRESHOLD_MS: int = 500
    BIOMETRIC_FAIL_WEIGHT: int = 50
    AUTH_FAIL_WEIGHT: int = 10
    BLOCK_THRESHOLD: int = 100
    
    class Config:
        env_file = ".env"

config = Settings()
