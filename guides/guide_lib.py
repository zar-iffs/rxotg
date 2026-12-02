# Shared look for the RxOTG guides (ReportLab). Matches the v1.13 guides: navy band, teal numbered steps, soft callouts.
from reportlab.lib.pagesizes import A4
from reportlab.lib import colors
from reportlab.lib.styles import ParagraphStyle
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import (BaseDocTemplate, PageTemplate, Frame, Paragraph, Spacer, Table, TableStyle,
                                NextPageTemplate, PageBreak, Flowable, KeepTogether, Image)

pdfmetrics.registerFont(TTFont('DV', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'))
pdfmetrics.registerFont(TTFont('DV-B', '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'))
pdfmetrics.registerFontFamily('DV', normal='DV', bold='DV-B', italic='DV', boldItalic='DV-B')

NAVY = colors.HexColor('#12374D'); TEAL = colors.HexColor('#0E7C86'); INK = colors.HexColor('#274353')
GREY = colors.HexColor('#6B7F8C'); SOFT = colors.HexColor('#EAF5F4'); LINE = colors.HexColor('#D5E0E3')
AMBER_BG = colors.HexColor('#FFF3DC'); AMBER = colors.HexColor('#7A4A00'); LIGHT = colors.HexColor('#C9E6E8')
W, H = A4; MARGIN = 48; CW = W - 2 * MARGIN

body = ParagraphStyle('body', fontName='DV', fontSize=9.6, leading=14.2, textColor=INK, spaceAfter=7)
cell = ParagraphStyle('cell', parent=body, spaceAfter=0, fontSize=9.4, leading=13.4)
cellb = ParagraphStyle('cellb', parent=cell, fontName='DV-B')
note = ParagraphStyle('note', parent=body, fontSize=8.8, leading=13, spaceAfter=0)
link = ParagraphStyle('link', parent=body, fontName='DV-B', fontSize=10, textColor=TEAL, spaceAfter=11, leftIndent=12)
h2 = ParagraphStyle('h2', parent=body, fontName='DV-B', fontSize=14, leading=18, textColor=TEAL, spaceBefore=6, spaceAfter=8)
h3 = ParagraphStyle('h3', parent=body, fontName='DV-B', fontSize=10.6, leading=14, textColor=NAVY, spaceBefore=6, spaceAfter=5, keepWithNext=1)
cap = ParagraphStyle('cap', parent=body, fontSize=8.4, leading=12, textColor=GREY)


class Num(Flowable):
    def __init__(self, n):
        super().__init__(); self.n = str(n); self.width = 22; self.height = 22
    def wrap(self, aw, ah): return (22, 22)
    def draw(self):
        c = self.canv; c.setFillColor(TEAL); c.circle(11, 11, 10, stroke=0, fill=1)
        c.setFillColor(colors.white); c.setFont('DV-B', 9.5); c.drawCentredString(11, 7.6, self.n)


def P(t, s=body): return Paragraph(t, s)


def step(n, text):
    t = Table([[Num(n), P(text, cell)]], colWidths=[34, CW - 34])
    t.setStyle(TableStyle([('VALIGN', (0, 0), (-1, -1), 'TOP'), ('LEFTPADDING', (0, 0), (-1, -1), 0), ('RIGHTPADDING', (0, 0), (-1, -1), 0),
                           ('TOPPADDING', (0, 0), (-1, -1), 0), ('BOTTOMPADDING', (0, 0), (-1, -1), 11)]))
    t.hAlign = 'LEFT'; return t


def callout(text, kind='soft'):
    bg, fg = (SOFT, INK) if kind == 'soft' else (AMBER_BG, AMBER)
    st = ParagraphStyle('c', parent=note, textColor=fg)
    t = Table([[P(text, st)]], colWidths=[CW - 4])
    t.setStyle(TableStyle([('BACKGROUND', (0, 0), (-1, -1), bg), ('ROUNDEDCORNERS', [9, 9, 9, 9]), ('LEFTPADDING', (0, 0), (-1, -1), 14),
                           ('RIGHTPADDING', (0, 0), (-1, -1), 14), ('TOPPADDING', (0, 0), (-1, -1), 11), ('BOTTOMPADDING', (0, 0), (-1, -1), 11)]))
    t.hAlign = 'LEFT'; return KeepTogether([t, Spacer(1, 10)])


def info(rows, w1=130):
    data = [[P(a, cellb), P(b, cell)] for a, b in rows]
    t = Table(data, colWidths=[w1, CW - w1])
    t.setStyle(TableStyle([('VALIGN', (0, 0), (-1, -1), 'TOP'), ('LINEBELOW', (0, 0), (-1, -1), 0.5, LINE), ('LEFTPADDING', (0, 0), (-1, -1), 4),
                           ('RIGHTPADDING', (0, 0), (-1, -1), 8), ('TOPPADDING', (0, 0), (-1, -1), 8), ('BOTTOMPADDING', (0, 0), (-1, -1), 8)]))
    t.hAlign = 'LEFT'; return [t, Spacer(1, 10)]


def build(path, title, footer, label, sections, pdf_title, story_fn):
    """sections: list of (key, title, subtitle). story_fn(add_section) -> list of flowables."""
    def make_band(key, ttl, sub):
        def on_page(c, doc):
            c.saveState(); c.setFillColor(NAVY); c.rect(0, H - 108, W, 108, stroke=0, fill=1)
            c.setFillColor(LIGHT); c.setFont('DV-B', 8.3); c.drawString(MARGIN, H - 30, label)
            c.setFillColor(colors.white); c.setFont('DV-B', 22); c.drawString(MARGIN, H - 66, ttl)
            c.setFillColor(colors.HexColor('#B7CBD6')); c.setFont('DV', 8.6); c.drawString(MARGIN, H - 90, sub)
            c.setStrokeColor(LINE); c.setLineWidth(0.6); c.line(MARGIN, 50, W - MARGIN, 50)
            c.setFillColor(GREY); c.setFont('DV', 7.6); c.drawString(MARGIN, 36, footer); c.drawRightString(W - MARGIN, 36, str(doc.page))
            c.bookmarkPage(key); c.addOutlineEntry(ttl, key, 0, 0)
            c.restoreState()
        return on_page
    doc = BaseDocTemplate(path, pagesize=A4, title=pdf_title, author='RxOTG', subject='Panduan pengguna RxOTG 2.0',
                          leftMargin=MARGIN, rightMargin=MARGIN, topMargin=126, bottomMargin=66)
    frame = Frame(MARGIN, 66, CW, H - 126 - 66, leftPadding=0, rightPadding=0, topPadding=0, bottomPadding=0, id='f')
    doc.addPageTemplates([PageTemplate(id=k, frames=[frame], onPage=make_band(k, t, s)) for k, t, s in sections])
    story = []
    first = True
    def add_section(key):
        nonlocal first
        if first: first = False
        else: story.extend([NextPageTemplate(key), PageBreak()])
    story_fn(story, add_section)
    doc.build(story)
