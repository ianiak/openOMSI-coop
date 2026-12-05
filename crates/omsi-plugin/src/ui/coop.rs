//! Native presentation for the Cooperativo V3. The plugin supplies the session's data and
//! handles actions; layout, colors and compact panels belong here, not to Lua.
use super::{Align, Anchor, Element, Kind, Panel, Rgba, RowAlign, Weight, parse_panel};
use crate::api::Value;
use std::path::Path;

const INK: Rgba = Rgba([34, 34, 34, 255]);
const LINE: Rgba = Rgba([188, 188, 188, 255]);
const DARK: Rgba = Rgba([0, 0, 0, 205]);
const LIGHT_INK: Rgba = Rgba([235, 235, 235, 255]);
const DARK_BUTTON: Rgba = Rgba([44, 44, 44, 255]);
const DARK_LINE: Rgba = Rgba([100, 100, 100, 160]);

fn element(kind: Kind) -> Element {
    Element { id: None, color: None, grow: false, clickable: false, kind }
}
fn text(s: impl Into<String>, size: f32, align: Align) -> Element {
    let mut e = element(Kind::Text { text: s.into(), size, align, weight: Weight::Regular, wrap: true });
    e.color = Some(INK); e
}
fn button(id: &str, label: &str, grow: bool) -> Element {
    let mut e = element(Kind::Button { text: label.into(), icon: None });
    e.id = Some(id.into()); e.grow = grow; e
}
fn row(children: Vec<Element>) -> Element {
    element(Kind::Row { children, gap: 6.0, align: RowAlign::Start })
}
fn divider() -> Element {
    let mut e = element(Kind::Divider); e.color = Some(LINE); e
}
// All Cooperativo panels use the same dark, translucent theme.
fn dark_style(p: &mut Panel) {
    p.background = Some(DARK);
    p.background_gradient = None;
    p.radius = 8.0;
    p.draggable = true;
    p.grab = true;
    fn tint(e: &mut Element) {
        match &mut e.kind {
            Kind::Text { .. } => e.color = Some(LIGHT_INK),
            Kind::Button { .. } => e.color = Some(if e.id.is_some() { DARK_BUTTON } else { Rgba([35, 35, 35, 190]) }),
            Kind::Divider => e.color = Some(DARK_LINE),
            Kind::Row { children, .. } => children.iter_mut().for_each(tint),
            _ => {},
        }
    }
    p.children.iter_mut().for_each(tint);
}
fn grown_text(s: impl Into<String>, size: f32) -> Element {
    let mut e = text(s, size, Align::Center); e.grow = true; e
}
fn inactive_button(label: &str) -> Element {
    element(Kind::Button { text: label.into(), icon: None })
}
fn str_arg(t: &Value, key: &str) -> String {
    t.get(key).and_then(Value::to_text).unwrap_or_default().chars().take(100).collect()
}
fn flag(t: &Value, key: &str) -> bool { matches!(t.get(key), Some(Value::Bool(true))) }
fn width(t: &Value, fallback: f32) -> f32 {
    t.get("width").and_then(Value::as_f64).filter(|v| v.is_finite())
        .map(|v| (v as f32).clamp(120.0, 600.0)).unwrap_or(fallback)
}
fn coord(t: &Value, key: &str, fallback: f32) -> f32 {
    t.get(key).and_then(Value::as_f64).filter(|v| v.is_finite())
        .map(|v| (v as f32).clamp(-10000.0, 10000.0)).unwrap_or(fallback)
}
fn show(v: String) -> String { if v.is_empty() { "—".into() } else { v } }

/// Layout contract: the mode selects a native panel; only the as-yet unmigrated editors
/// use the regular table parser. No business logic is moved into the renderer.
pub fn build(t: &Value, folder: Option<&Path>) -> Result<Panel, String> {
    if !t.is_table() { return Err("Cooperativo: a table is required".into()); }
    let mode = str_arg(t, "mode");
    let mut p = Panel { anchor: Anchor::TopRight, x: 10.0, y: 10.0, width: width(t, 310.0),
        padding: 8.0, gap: 5.0, ..Panel::default() };
    match mode.as_str() {
        "regular" => { p = parse_panel(t, folder)?; }
        "mini" => {
            p.padding = 4.0; p.gap = 0.0;
            let mut title = text("Cooperativo V2", 16.0, Align::Left); title.grow = true;
            p.children = vec![row(vec![title, button("restore_main", "▾", false)])];
        }
        "owner" => {
            p.children = vec![row(vec![button("revoke", "Desativar", true), button("main_min", "Minim. Painel", true)]), divider()];
        }
        "request" => {
            p.children = vec![text(format!("Ônibus de: {}", show(str_arg(t, "name"))), 18.0, Align::Left),
                row(vec![button("request", "Cobrador", true), button("main_min", "Minim. Painel", true)])];
        }
        "info" | "info_mini" => {
            p.anchor = Anchor::Top; p.x = coord(t,"x", 90.0); p.y = coord(t,"y", 160.0); p.width = width(t, 285.0);
            if mode == "info_mini" {
                p.width = 70.0; p.padding = 4.0;
                p.children = vec![row(vec![button("info_restore", "▾", false)])];
            } else {
                p.children = vec![row(vec![button("info_min", "▴", false)]),
                    row(vec![grown_text("Passageiros", 16.0), grown_text("Próx. parada", 16.0)]),
                    row(vec![grown_text(show(str_arg(t,"count")), 18.0), grown_text(show(str_arg(t,"stop")), 16.0)]), divider()];
            }
        }
        "drawer_choice" | "currency_choice" => {
            p.width = width(t, 230.0).min(250.0);
            p.anchor = Anchor::Center; p.x = 0.0; p.y = 0.0;
            p.padding = 12.0; p.gap = 10.0;
            p.children = if mode == "drawer_choice" {
                vec![text("Selecione a Gaveta", 18.0, Align::Left), button("choose_virtual", "Virtual", true), button("choose_car", "Do Carro", true)]
            } else {
                vec![text("Qual moeda deseja utilizar?", 18.0, Align::Left),
                    if flag(t,"physical") { button("choose_real", "Real", true) } else { inactive_button("Real (indisponível)") },
                    button("choose_map", "Do Mapa", true)]
            };
        }
        "cash" => {
            p.anchor = Anchor::Center; p.x = coord(t,"x", -175.0); p.y = coord(t,"y", -10.0); p.width = width(t, 168.0);
            let currency = str_arg(t,"currency");
            let value = |key: &str| format!("{} {}", currency, show(str_arg(t,key)));
            p.children = vec![text("Recebido", 18.0, Align::Left), text(value("paid"), 18.0, Align::Left), divider(),
                text("Troco certo", 18.0, Align::Left), text(value("due"), 18.0, Align::Left), divider(),
                text("Troco Atual", 18.0, Align::Left), text(value("given"), 18.0, Align::Left), divider()];
            if flag(t,"clear") { p.children.push(button("nclear","Limpar troco", true)); }
            else { p.children.push(inactive_button("Limpar troco")); }
            if flag(t,"release") { p.children.push(button("release","Roleta", true)); }
            else { p.children.push(inactive_button("Roleta")); }
        }
        _ => return Err(format!("Cooperativo: modo desconhecido {mode}")),
    }
    dark_style(&mut p);
    Ok(p)
}

/// The compact flag is read by the native renderer, not by a Lua timer.
pub fn compact(p: &Panel) -> bool {
    fn has(e: &Element) -> bool {
        matches!(e.id.as_deref(), Some("restore_main" | "info_restore")) ||
            matches!(&e.kind, Kind::Row { children, .. } if children.iter().any(has))
    }
    p.children.iter().any(has)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn args(mode: &str) -> Value { Value::map([("mode", Value::Str(mode.into()))]) }
    #[test]
    fn compact_has_dark_background_and_restore() {
        for mode in ["mini", "info_mini"] {
            let p = build(&args(mode), None).unwrap();
            assert!(compact(&p) && p.draggable && p.grab);
            assert_eq!(p.background, Some(DARK));
            assert_eq!(p.background_gradient, None);
        }
    }
    #[test]
    fn blocked_cash_has_no_release_action() {
        let p = build(&args("cash"), None).unwrap();
        assert!(!p.children.iter().any(|e| e.id.as_deref() == Some("release")));
        let p = build(&Value::map([("mode",Value::Str("cash".into())),("release",Value::Bool(true))]), None).unwrap();
        assert!(p.children.iter().any(|e| e.id.as_deref() == Some("release")));
    }
    #[test]
    fn all_revised_modes_use_dark_style() {
        for mode in ["mini", "owner", "request", "info", "info_mini", "cash", "drawer_choice", "currency_choice"] {
            let p = build(&args(mode), None).unwrap();
            assert_eq!(p.background, Some(DARK));
            assert!(p.background_gradient.is_none() && p.draggable && p.grab);
        }
    }
    #[test]
    fn regular_panel_removes_legacy_gradient() {
        let p = build(&Value::map([("mode", Value::Str("regular".into())),
            ("background_top", Value::Str("#FFFFFF".into())),
            ("background_bottom", Value::Str("#EF9DFA".into())),
            ("children", Value::List(vec![Value::map([("type", "text".into()), ("text", "Teste".into())])]))]), None).unwrap();
        assert_eq!(p.background, Some(DARK));
        assert_eq!(p.background_gradient, None);
        assert_eq!(p.children[0].color, Some(LIGHT_INK));
        assert!(p.draggable && p.grab);
    }
    #[test]
    fn currency_real_requires_native_support() {
        let p = build(&args("currency_choice"), None).unwrap();
        assert!(!p.children.iter().any(|e| e.id.as_deref() == Some("choose_real")));
        let p = build(&Value::map([("mode", Value::Str("currency_choice".into())), ("physical", Value::Bool(true))]), None).unwrap();
        assert!(p.children.iter().any(|e| e.id.as_deref() == Some("choose_real")));
    }

}
