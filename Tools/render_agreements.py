"""Render the versioned, bundled agreements from their English source."""
from pathlib import Path
from xml.sax.saxutils import escape
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.lib.colors import HexColor
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer

ROOT = Path(__file__).resolve().parents[1]
fonts = Path("/System/Library/Fonts/Supplemental")
pdfmetrics.registerFont(TTFont("AgreementBody",str(fonts / "Arial.ttf")))
pdfmetrics.registerFont(TTFont("AgreementHead",str(fonts / "Arial Bold.ttf")))
STYLES = {
    "title": ParagraphStyle("title",fontName="AgreementHead",fontSize=24,leading=29,textColor=HexColor("#153F49")),
    "section": ParagraphStyle("section",fontName="AgreementHead",fontSize=13,leading=16,textColor=HexColor("#155B66")),
    "body": ParagraphStyle("body",fontName="AgreementBody",fontSize=10.5,leading=14),
}
for source in sorted((ROOT / "Docs" / "Agreements").glob("*.md")):
    output = ROOT / "Tati" / "Resources" / (source.stem + ".pdf")
    flow = []
    for raw in source.read_text().splitlines():
        if not raw.strip():
            continue
        kind = "section" if raw.startswith("## ") else "title" if raw.startswith("# ") else "body"
        flow.extend([Paragraph(escape(raw.lstrip("# ")), STYLES[kind]), Spacer(1, 6)])
    SimpleDocTemplate(str(output),pagesize=A4,rightMargin=45,leftMargin=45,topMargin=40,bottomMargin=40,
                      title=source.stem,author="Tati").build(flow)
