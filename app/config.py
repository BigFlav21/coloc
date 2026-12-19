from pydantic_settings import BaseSettings, SettingsConfigDict

DEFAULT_SECRET = "dev-insecure-change-me"


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_prefix="COLOC_", extra="ignore")

    secret_key: str = DEFAULT_SECRET
    database_url: str = "sqlite:///./data/coloc.db"
    cookie_secure: bool = False
    session_days: int = 90
    timezone: str = "Europe/Paris"
    # Assistant (API compatible OpenAI, ici la passerelle Ollama du PC de Flav via Tailscale).
    # Sans URL ni clé, l'assistant est désactivé.
    llm_base_url: str = ""
    llm_api_key: str = ""
    llm_model: str = "coloc-chat"
    # Prénoms autorisés, séparés par des virgules ; vide = tous les utilisateurs connectés.
    llm_users: str = ""
    # Dossiers de l'assistant : un sous-dossier par coloc.
    files_dir: str = "./data/assistant-fichiers"
