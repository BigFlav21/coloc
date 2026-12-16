"""Outils donnés à l'assistant : lister, lire et écrire des fichiers texte.

Chaque coloc a son dossier, choisi d'après la session, jamais d'après le modèle.
Rien d'autre n'est exécutable : un nom d'outil inconnu est refusé.
"""

import json
import re
from pathlib import Path

NAME_RE = re.compile(r"^\w[\w .-]{0,80}\.(md|txt|csv)$")
MAX_FILE_BYTES = 100_000
MAX_FILES = 50
MAX_READ_CHARS = 20_000  # au-delà, le contexte du modèle déborde


class ToolError(Exception):
    """Refus renvoyé tel quel au modèle."""


def _function(tool: str, description: str, **params: str) -> dict:
    return {"type": "function", "function": {
        "name": tool,
        "description": description,
        "parameters": {
            "type": "object",
            "properties": {k: {"type": "string", "description": v} for k, v in params.items()},
            "required": list(params),
        },
    }}


SCHEMAS = [
    _function("list_files", "Liste les fichiers du dossier de l'utilisateur."),
    _function("read_file", "Lit un fichier du dossier de l'utilisateur.", name="Nom du fichier, par exemple notes.md"),
    _function("write_file", "Crée ou remplace un fichier texte dans le dossier de l'utilisateur.",
              name="Nom du fichier en .md, .txt ou .csv, sans dossier", content="Contenu complet du fichier"),
]


class Workspace:
    def __init__(self, root: str | Path, user_id: int):
        self.dir = Path(root) / str(int(user_id))

    def path(self, name) -> Path:
        if not isinstance(name, str) or not NAME_RE.fullmatch(name):
            raise ToolError("Nom de fichier refusé : .md, .txt ou .csv, sans dossier.")
        path = self.dir / name
        if path.is_symlink():
            raise ToolError("Nom de fichier refusé.")
        return path

    def files(self) -> list[str]:
        if not self.dir.is_dir():
            return []
        return sorted(p.name for p in self.dir.iterdir()
                      if p.is_file() and not p.is_symlink() and NAME_RE.fullmatch(p.name))

    def read(self, name) -> str:
        path = self.path(name)
        if not path.is_file():
            raise ToolError("Ce fichier n'existe pas.")
        text = path.read_text(encoding="utf-8", errors="replace")
        if len(text) > MAX_READ_CHARS:
            return text[:MAX_READ_CHARS] + "\n[fichier tronqué]"
        return text

    def write(self, name, content) -> str:
        path = self.path(name)
        if not isinstance(content, str):
            raise ToolError("Contenu manquant.")
        data = content.encode("utf-8", errors="replace")
        if len(data) > MAX_FILE_BYTES:
            raise ToolError(f"Fichier trop gros ({MAX_FILE_BYTES // 1000} Ko maximum).")
        if not path.exists() and len(self.files()) >= MAX_FILES:
            raise ToolError(f"Dossier plein ({MAX_FILES} fichiers maximum).")
        self.dir.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return f"Fichier {name} enregistré."

    def run(self, tool: str, arguments: str) -> str:
        """Exécute un appel du modèle et renvoie toujours un texte."""
        try:
            args = json.loads(arguments or "{}")
            if not isinstance(args, dict):
                raise ValueError
            if tool == "list_files":
                return "\n".join(self.files()) or "Le dossier est vide."
            if tool == "read_file":
                return self.read(args.get("name"))
            if tool == "write_file":
                return self.write(args.get("name"), args.get("content"))
            raise ToolError("Outil non autorisé.")
        except ValueError:
            return "Erreur : arguments illisibles."
        except ToolError as exc:
            return f"Erreur : {exc}"
        except OSError:
            return "Erreur : fichier inaccessible."
