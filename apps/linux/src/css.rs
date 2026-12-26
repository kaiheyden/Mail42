//! Aussehen aus den Design-Werten des Kerns (gleiche Farben wie Android, Mac, Windows und iPhone).

use mail42_core::Theme;

pub fn build(t: &Theme) -> String {
    let c = &t.colors;
    let ty = &t.typography;
    let font = if t.typography.font_family.trim().is_empty() {
        "Inter".to_string()
    } else {
        t.typography.font_family.clone()
    };
    let pad = t.metrics.row_padding as i32 + 6;
    format!(
        r#"
.m42-root button, .m42-home button, .m42-page button, .m42-bt button {{ font-weight: normal; }}
.m42-new-mail, .m42-reply, .m42-tab.active, .m42-brand-pill {{ font-weight: 600; }}
window, .m42-root {{ font-family: "{font}", "Inter", "Cantarell", sans-serif; }}
.m42-root {{ background: #000000; }}

/* Schwarzer Streifen oben wie in der Klug Zentrale. */
.m42-strip {{ background: #000000; color: #F2F2EF; min-height: 44px; padding: 0 10px; }}
.m42-strip button {{ color: #E8E8E4; }}
.m42-strip button:hover {{ background: rgba(255,255,255,0.08); }}
.m42-account-label {{ letter-spacing: 3px; font-size: 12px; font-weight: 600; color: #E8E8E4; }}
.m42-icon {{ min-width: 30px; min-height: 30px; padding: 4px; border-radius: 8px; }}

/* Seitenleiste: immer schwarz. */
.m42-sidebar {{ background: #000000; color: #F2F2EF; }}
.m42-side-row {{ background: transparent; color: #E8E8E4; border-radius: 10px; margin: 1px 8px; padding: 0 4px; min-height: 40px; }}
.m42-side-row label {{ font-weight: normal; }}
.m42-side-row:hover {{ background: rgba(255,255,255,0.06); }}
.m42-side-row.active {{ background: #1C1C1B; color: #FFFFFF; }}
.m42-sidebar button.flat label {{ font-weight: normal; }}
.m42-sidebar row {{ background: transparent; color: #E8E8E4; border-radius: 10px; margin: 1px 8px; padding: 0; }}
.m42-sidebar row:hover {{ background: rgba(255,255,255,0.06); }}
.m42-sidebar row:selected {{ background: #1C1C1B; color: #FFFFFF; }}
.m42-sidebar .m42-side-title {{ font-size: 15px; padding: 9px 10px; }}
.m42-sidebar .m42-side-count {{ color: {brand}; font-size: 13px; padding-right: 10px; }}
.m42-sidebar .m42-side-count.quiet {{ color: #8F8F8A; }}
.m42-side-heading {{ color: #8F8F8A; font-size: 11px; letter-spacing: 2px; font-weight: 600; padding: 16px 18px 4px 18px; }}
.m42-new-mail {{ background: #F2F2EF; color: #1C1C1A; border-radius: 12px; padding: 10px 16px; margin: 10px 10px 8px 10px; font-weight: 600; font-size: 15px; }}
.m42-new-mail:hover {{ background: #FFFFFF; }}
.m42-side-link {{ color: #A3A39E; font-size: 14px; }}
.m42-side-link:hover {{ color: #FFFFFF; background: transparent; }}
.m42-event-card {{ background: #141413; border-radius: 10px; padding: 8px 12px; margin: 3px 10px; border-left: 3px solid #4A7BFF; }}
.m42-event-time {{ color: #A3A39E; font-size: 12px; }}
.m42-event-title {{ color: #F2F2EF; font-size: 14px; }}
.m42-event-day {{ color: #F2F2EF; font-size: 14px; font-weight: 600; padding: 10px 18px 2px 18px; }}
.m42-event-day.today {{ color: {brand}; }}

/* Helle (oder im Dunkelmodus schwarze) Flächen mit runder Kante oben. */
.m42-panel {{ background: {list}; color: {text}; border-radius: 14px 14px 0 0; }}
.m42-reader-panel {{ background: {card}; color: {text}; border-radius: 14px 14px 0 0; }}
.m42-page {{ background: {page}; color: {text}; border-radius: 14px 14px 0 0; }}

.m42-list-title {{ color: {text2}; font-size: 15px; }}
.m42-tab {{ background: transparent; color: {text2}; font-size: 16px; padding: 4px 2px; margin-right: 18px; border-radius: 0; border-bottom: 2px solid transparent; min-height: 0; }}
.m42-tab:hover {{ background: transparent; color: {text}; }}
.m42-tab.active {{ color: {text}; border-bottom: 2px solid {brand}; font-weight: 600; }}
.m42-search {{ background: {surface}; color: {text}; border-radius: 10px; }}

list.m42-list {{ background: {list}; }}
list.m42-list row {{ background: {list}; color: {text}; padding: 0; border-bottom: 1px solid {sep}; }}
list.m42-list row:hover {{ background: {hover}; }}
list.m42-list row:selected {{ background: {selection}; color: {text}; }}
list.m42-list row.m42-section-row {{ border-bottom: none; }}
list.m42-list row.m42-section-row:hover {{ background: {list}; }}
.m42-row {{ padding: {pad}px 18px {pad}px 8px; }}
.m42-sender {{ font-size: {body}px; font-weight: 500; }}
.m42-sender.unread {{ font-weight: 700; }}
.m42-subject {{ font-size: {body}px; }}
.m42-subject.unread {{ font-weight: 600; }}
.m42-preview {{ color: {text2}; font-size: 13px; }}
.m42-date {{ color: {text3}; font-size: 12px; }}
.m42-flag {{ color: {flag}; }}
.m42-section {{ color: {text3}; font-size: 11px; font-weight: 600; letter-spacing: 2px; padding: 16px 18px 6px 26px; }}
.m42-chip {{ border-radius: 6px; padding: 1px 7px; font-size: 12px; margin-top: 4px; }}
.m42-more {{ color: {link}; }}

/* Lesebereich */
.m42-reader-subject {{ font-size: {title}px; font-weight: 600; }}
.m42-reader-from {{ font-size: {headline}px; font-weight: 500; }}
.m42-reader-meta {{ color: {text2}; font-size: 14px; }}
.m42-hint {{ background: {surface}; border-radius: 12px; padding: 10px 14px; }}
.m42-hint.attention {{ background: alpha({brand}, 0.12); }}
.m42-hint-title {{ font-weight: 600; }}
.m42-warning {{ background: alpha({danger}, 0.12); color: {danger}; border-radius: 10px; padding: 8px 12px; }}
.m42-attachment {{ background: {surface}; border-radius: 10px; padding: 6px 10px; color: {text}; }}
.m42-attachment:hover {{ background: {surface_hover}; }}
.m42-bottom-bar {{ background: {surface}; padding: 10px 18px; }}
.m42-reply {{ background: {accent}; color: {on_accent}; border-radius: 999px; padding: 8px 22px; font-weight: 600; }}
.m42-reply:hover {{ background: alpha({accent}, 0.85); }}
.m42-empty {{ color: {text3}; font-size: 15px; }}

/* Knöpfe im Inhalt */
.m42-pill {{ border-radius: 999px; padding: 4px 14px; }}
.m42-brand-pill {{ border-radius: 999px; padding: 4px 14px; border: 1px solid {brand}; color: {brand}; background: transparent; }}
.m42-brand-pill:hover {{ background: alpha({brand}, 0.12); }}
.m42-link {{ color: {link}; }}
.m42-danger {{ color: {danger}; }}

/* Startseite */
.m42-home {{ background: {home_bg}; color: {home_text}; }}
.m42-bt-word {{ font-size: 30px; font-weight: 600; color: {home_text}; }}
.m42-home-date {{ color: {home_text2}; font-size: 17px; }}
.m42-home-link {{ background: transparent; color: {home_text}; font-size: 17px; padding: 6px 10px; }}
.m42-home-link:hover {{ background: alpha({home_text}, 0.06); }}
.m42-tile {{ background: {home_tile}; border: 1px solid {home_line}; border-radius: 22px; padding: 18px 22px; }}
.m42-tile:hover {{ border-color: alpha({brand}, 0.5); }}
.m42-tile-title {{ color: {home_text2}; font-size: 12px; letter-spacing: 3px; font-weight: 600; }}
.m42-tile-count {{ font-size: 64px; font-weight: 300; color: {home_text}; }}
.m42-tile-text {{ color: {home_text}; font-size: 15px; }}
.m42-tile-hint {{ color: {home_text2}; font-size: 14px; }}
.m42-suggest {{ background: alpha({brand}, 0.08); border: 1px solid alpha({brand}, 0.45); border-radius: 22px; padding: 16px 22px; }}
.m42-suggest-title {{ color: {brand}; font-size: 12px; letter-spacing: 3px; font-weight: 700; }}

/* Deep Thought */
.m42-bt {{ background: #050505; color: #F2F2EF; }}
.m42-bt-me {{ background: #1C1C1B; border-radius: 16px; padding: 10px 14px; }}
.m42-bt-it {{ padding: 6px 2px; }}
.m42-bt-entry {{ background: #141413; color: #F2F2EF; border-radius: 14px; padding: 6px 10px; }}
.m42-bt-confirm {{ background: alpha({brand}, 0.12); border: 1px solid alpha({brand}, 0.5); border-radius: 14px; padding: 12px 14px; }}

/* Start (Intro) */
.m42-intro {{ background: #000000; color: #F2F2EF; }}
.m42-start-button {{ background: rgba(88,180,255,0.08); color: #EAF4FF; border: 1px solid rgba(120,190,255,0.55); border-radius: 999px; padding: 10px 30px; font-size: 16px; letter-spacing: 1px; box-shadow: 0 0 22px rgba(88,180,255,0.35); }}
.m42-start-button:hover {{ background: rgba(88,180,255,0.16); box-shadow: 0 0 30px rgba(88,180,255,0.55); }}
.m42-intro-tagline {{ color: #A3A39E; font-size: 15px; }}
.m42-mode-switch {{ color: #8F8F8A; font-size: 12px; }}

/* Schreiben */
.m42-compose {{ background: {card}; color: {text}; }}
.m42-field-label {{ color: {text3}; min-width: 64px; }}
.m42-field {{ background: transparent; border: none; box-shadow: none; outline: none; }}
.m42-compose-body {{ font-size: {reading}px; background: {card}; color: {text}; }}
.m42-compose-body text {{ background: {card}; color: {text}; }}
.m42-history {{ color: {text2}; }}
.m42-separator {{ background: {sep}; min-height: 1px; }}

/* Kalender */
.m42-cal-day {{ border-radius: 10px; padding: 4px; min-height: 84px; }}
.m42-cal-day:hover {{ background: {hover}; }}
.m42-cal-day.today .m42-cal-num {{ color: {brand}; font-weight: 700; }}
.m42-cal-day.other {{ opacity: 0.45; }}
.m42-cal-day.picked {{ background: {selection}; }}
.m42-cal-num {{ font-size: 13px; }}
.m42-cal-event {{ font-size: 11px; border-radius: 5px; padding: 0 4px; }}
.m42-cal-weekday {{ color: {text3}; font-size: 12px; font-weight: 600; }}
.m42-agenda-time {{ color: {text2}; min-width: 110px; }}
"#,
        brand = c.brand,
        accent = c.accent,
        on_accent = c.on_accent,
        list = c.list,
        card = c.card,
        page = c.page,
        text = c.text_primary,
        text2 = c.text_secondary,
        text3 = c.text_tertiary,
        sep = c.separator,
        hover = c.hover,
        selection = c.selection,
        surface = c.surface,
        surface_hover = c.surface_hover,
        flag = c.flag,
        link = c.link,
        danger = c.danger,
        body = ty.body + 1.0,
        title = ty.title + 2.0,
        headline = ty.headline,
        reading = ty.reading,
        home_bg = if t.dark { "#0A0A0A" } else { "#F6F6F4" },
        home_text = if t.dark { "#F2F2EF" } else { "#1C1C1A" },
        home_text2 = if t.dark { "#A3A39E" } else { "#6E6E69" },
        home_tile = if t.dark { "#0F0F0F" } else { "#FFFFFF" },
        home_line = if t.dark { "#262624" } else { "#E2E2DD" },
    )
}
