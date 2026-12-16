"""Rendu Markdown des réponses de l'assistant, sans HTML brut ni images."""

from markdown_it import MarkdownIt


def _link_open(self, tokens, idx, options, env):
    tokens[idx].attrSet("target", "_blank")
    tokens[idx].attrSet("rel", "noopener noreferrer")
    return self.renderToken(tokens, idx, options, env)


# html=False : les balises écrites par le modèle sont échappées.
# Pas d'images : elles feraient charger une adresse choisie par le modèle.
_md = MarkdownIt("commonmark", {"html": False, "breaks": True}).enable(["table", "strikethrough"]).disable("image")
_md.add_render_rule("link_open", _link_open)


def render(text: str) -> str:
    return _md.render(text)
