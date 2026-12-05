//! Authorized remote conductor mouse gestures, applied atomically on release. No arbitrary script execution.
use crate::App;
use omsi_sim::VehicleInstance;

/// Limit this first build to known families of cabin controls. Unknown custom events
/// must be reviewed instead of granting every script trigger or driving controls.
/// The denomination encoded by a conventional OMSI cashdesk button, in cents.
/// Do not treat its script's GiveChangeCoin index as a monetary value.
fn changer_cents(event: &str) -> Option<u32> {
    let lower = event.to_ascii_lowercase();
    let tail = lower.strip_prefix("cashdesk_changer_")?;
    let (whole, fraction) = tail.split_once('_')?;
    if whole.is_empty() || !whole.bytes().all(|b| b.is_ascii_digit())
        || fraction.len() != 2 || !fraction.bytes().all(|b| b.is_ascii_digit()) { return None; }
    let cents = whole.parse::<u32>().ok()?.checked_mul(100)?.checked_add(fraction.parse::<u32>().ok()?)?;
    (cents > 0).then_some(cents)
}
fn cash_label(cents: u32) -> String {
    if cents < 100 { format!("{cents}c") }
    else if cents % 100 == 0 { format!("R${}", cents / 100) }
    else { format!("R${},{:02}", cents / 100, cents % 100) }
}
pub(crate) fn hover_label(app: &App) -> Option<String> {
    changer_cents(&target(app)?.1).map(cash_label)
}
fn denomination_index(values: impl Iterator<Item = f32>, cents: u32) -> Option<usize> {
    values.enumerate().find_map(|(i, value)| {
        (value.is_finite() && value > 0.0 && ((value as f64)*100.0 - f64::from(cents)).abs() < 0.001).then_some(i)
    })
}
fn cash_event(event: &str) -> bool {
    let n = event.to_ascii_lowercase();
    n.starts_with("cashdesk_") || n.starts_with("ev_ticketsale_") || n.starts_with("ticketprinter") || n.starts_with("ticket_")
}
fn allowed(event: &str) -> bool {
    if event.is_empty() || event.len() > 100 || !event.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_') { return false; }
    if cash_event(event) { return true; }
    let n = event.to_ascii_lowercase();
    ["cp_fahrerfenster", "cp_fortochka", "cp_klappfenster", "cp_dachluke", "cp_fahrertuer",
     "cp_licht_", "cp_klima_", "cp_heizluefter", "taster_klima", "ibis_", "bus_door", "cp_doorentriegelung_", "door_haltewunsch",
     "cp_dummy_sw", "peca_", "ticket_", "askp_"].iter().any(|prefix| n.starts_with(*prefix))
        || matches!(n.as_str(), "door0" | "door1" | "door2" | "door3" | "door4" | "blinker_warn_toggle")
        || omsi_lan::passenger::passenger_trigger(event)
}
fn declared_mesh(bus: &VehicleInstance, event: &str) -> Option<usize> {
    bus.ty.meshes.iter().enumerate().find_map(|(i, m)| {
        let def = bus.ty.model.meshes.get(m.def_index)?;
        (def.mouse_event.as_deref() == Some(event) && bus.mesh_props.get(i)?.visible).then_some(i)
    })
}

pub(crate) struct Gesture {
    owner: u32,
    event: String,
    start: (f32, f32),
}

fn parse_gesture(text: &str) -> Option<(&str, f32, f32)> {
    let mut fields = text.split_ascii_whitespace();
    let event = fields.next()?;
    if !allowed(event) { return None; }
    // Accept a simple 2.6a click as well as the new gesture format.
    let Some(x) = fields.next() else { return Some((event, 0.0, 0.0)); };
    let dx: f32 = x.parse().ok()?;
    let dy: f32 = fields.next()?.parse().ok()?;
    if fields.next().is_some() || !dx.is_finite() || !dy.is_finite()
        || dx.abs() > 600.0 || dy.abs() > 600.0 { return None; }
    Some((event, dx, dy))
}
fn target(app: &App) -> Option<(u32, String)> {
    if app.menus.game_menu.is_some() || app.input.mouse_look || app.input.cursor_hidden.is_some()
        || app.xr.vr_nav_edit.is_some() || crate::coop_mesh::editing(app) { return None; }
    let id = crate::coop_drawer::active_owner(app)?;
    if let Some(p) = app.integrations.plugins.as_ref() {
        let ui = p.ui.borrow();
        let (x,y) = app.input.cursor;
        let panels = &app.integrations.plugin_panels;
        if (ui.focused() && panels.press_at(&ui,x,y).is_some()) || panels.grabs_at(&ui,x,y) { return None; }
    }
    let v = app.net.remotes.remotes.get(&id)?.vehicle();
    let (o,d,spread) = app.cursor_ray_now()?;
    let (i,_) = crate::player::pick_in(v,o,d,spread,crate::player::Reach(2.5),false)?;
    let event = v.ty.model.meshes.get(v.ty.meshes.get(i)?.def_index)?.mouse_event.as_ref()?;
    allowed(event).then(|| (id,event.clone()))
}
pub(crate) fn hover(app: &App) -> Option<String> { target(app).map(|(_,event)| event) }
pub(crate) fn mouse(app: &mut App) -> bool {
    let Some((id, event)) = target(app) else { return false; };
    app.gfx.coop_drawer.gesture = Some(Gesture { owner: id, event, start: app.input.cursor });
    true
}

pub(crate) fn cancel(app: &mut App) {
    app.gfx.coop_drawer.gesture = None;
}

/// On mouse-up, send a single bounded gesture. No remote held key can get stuck
/// on a lost packet. The motion is applied at release, not streamed live.
pub(crate) fn finish(app: &mut App) -> bool {
    let Some(g) = app.gfx.coop_drawer.gesture.take() else { return false; };
    if crate::coop_drawer::active_owner(app) != Some(g.owner)
        || app.menus.game_menu.is_some() || app.input.mouse_look
        || crate::coop_mesh::editing(app) { return true; }
    let scale = app.window.as_ref().map(|w| w.scale_factor() as f32).unwrap_or(1.0).max(0.1);
    let mut dx = ((app.input.cursor.0 - g.start.0) / scale).clamp(-600.0, 600.0);
    let mut dy = ((app.input.cursor.1 - g.start.1) / scale).clamp(-600.0, 600.0);
    if !dx.is_finite() || !dy.is_finite() { return true; }
    // Minor hand jitter should stay a click, not work a rotary control.
    if dx.abs() + dy.abs() < 4.0 { dx = 0.0; dy = 0.0; }
    if let Some(lan) = app.net.lan.as_mut() {
        log::info!("Cooperativo CTRL TX: to={} event={} dx={dx:.1} dy={dy:.1}", g.owner, g.event);
        lan.command(g.owner, &format!("coop-click {} {dx:.1} {dy:.1}", g.event));
    }
    true
}

/// Use the driver's actual mouse press/drag/release path, including the script
/// update and automatic drag/model-only animation fallback used by stock clicks.
pub(crate) fn receive(app: &mut App, from: u32, text: &str) {
    log::info!("Cooperativo CTRL RX: from={from} {text}");
    let Some((event, dx, dy)) = parse_gesture(text) else {
        log::warn!("Cooperativo CTRL REJECT: invalid event or motion"); return;
    };
    if app.session.on_foot.is_some() || app.settings.sim_thread {
        log::warn!("Cooperativo CTRL REJECT: driver on foot={} sim_thread={}", app.session.on_foot.is_some(), app.settings.sim_thread); return;
    }
    let permitted = app.net.lan.as_ref().is_some_and(|lan| {
        let bus = app.player.as_ref().map(|p| &p.vehicle);
        app.net.crew.may_serve(from, omsi_lan::passenger::aboard_inside(lan, from, bus))
    });
    if !permitted { log::warn!("Cooperativo CTRL REJECT: sender is not authorized conductor inside bus"); return; }
    let br = app.session.humans.as_ref().is_some_and(|h| h.coop_br_fare.is_some() || h.coop_br_sale.is_some());
    let physical = app.session.humans.as_ref().is_some_and(|h| h.coop_br_physical);
    let lower = event.to_ascii_lowercase();
    // In physical BRL mode, the original cashdesk buttons are useful, but native
    // ticket issuance must not bypass the BRL ledger and explicit release.
    if br && cash_event(event) && !(physical && (changer_cents(event).is_some()
        || (lower.starts_with("cashdesk_") && ["open", "close", "toggle", "drawer", "klapp", "deckel"].iter().any(|s| lower.contains(*s))))) {
        log::warn!("Cooperativo CTRL REJECT: native cash event in BRL mode"); return;
    }
    let Some(p) = app.player.as_mut() else { log::warn!("Cooperativo CTRL REJECT: no driver bus"); return; };
    let Some(i) = declared_mesh(&p.vehicle, event) else {
        log::warn!("Cooperativo CTRL REJECT: event not declared on a visible mesh: {event}"); return;
    };
    // Never steal a control currently held by the driver or cancel an ongoing drag.
    if p.pressed_mesh.is_some() || p.pressed_trailer_mesh.is_some() || p.auto_drag.is_some() {
        log::warn!("Cooperativo CTRL REJECT: driver control busy"); return;
    }
    // A conventional money button is value-based. Use the map's exact denomination
    // through the same validated queue as the Lua menu. No arbitrary index or conversion.
    // Never also fire its script: that would duplicate change or use its incompatible index.
    if event.to_ascii_lowercase().starts_with("cashdesk_changer_") {
        let Some(cents) = changer_cents(event) else {
            log::warn!("Cooperativo CTRL REJECT: unknown monetary button {event}"); return;
        };
        let Some((passenger, index)) = app.session.humans.as_ref().and_then(|h| {
            let index = if br {
                if !physical { return None; }
                omsi_sim::people::coop_br::DENOMINATIONS.iter().position(|v| *v == cents)?
            } else {
                let currency = h.money.as_ref()?.currency.as_ref()?;
                denomination_index(currency.coins.iter().chain(currency.bills.iter()).map(|(_, v)| *v), cents)?
            };
            Some((h.desk_busy?, index))
        }) else {
            log::warn!("Cooperativo CTRL REJECT: no active payment or denomination {cents}c in active currency"); return;
        };
        if crate::plugin_io::bus::coop_coin(app, passenger, index) {
            log::info!("Cooperativo CTRL APPLIED: {event} value={cents}c index={index}");
        } else { log::warn!("Cooperativo CTRL REJECT: change not accepted {event}"); }
        return;
    }
    p.vehicle.host.mouse = (0.0, 0.0);
    let plain = p.trigger_cab_control(event);
    p.pressed_mesh = Some(i);
    p.press_info = (plain, 0.0);
    if dx != 0.0 || dy != 0.0 { p.drag(dx, dy); }
    p.release();
    log::info!("Cooperativo CTRL APPLIED: event={event} plain={plain} auto_drag={}", p.auto_drag.is_some());
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn cash_values_not_indices() {
        assert_eq!(changer_cents("cashdesk_changer_0_50"), Some(50));
        assert_eq!(changer_cents("CASHDESK_CHANGER_2_00"), Some(200));
        assert_eq!(changer_cents("cashdesk_changer_0_5"), None);
        assert_eq!(changer_cents("cashdesk_changer_0_00"), None);
        assert_eq!(cash_label(25), "25c");
        assert_eq!(cash_label(200), "R$2");
        let v = [10.0, 0.25, 2.0, 0.5];
        assert_eq!(denomination_index(v.into_iter(), 50), Some(3));
        assert_eq!(denomination_index(v.into_iter(), 10), None);
    }
    #[test] fn gesture_parser_checks_bounds_and_finiteness() {
        assert_eq!(parse_gesture("IBIS_1"), Some(("IBIS_1", 0.0, 0.0)));
        assert_eq!(parse_gesture("cp_fahrerfenster_opn -20.5 0.0"), Some(("cp_fahrerfenster_opn", -20.5, 0.0)));
        for bad in ["IBIS_1 NaN 0", "IBIS_1 601 0", "IBIS_1 0", "IBIS_1 0 0 extra", "accelerator 0 0"] { assert!(parse_gesture(bad).is_none(), "{bad}"); }
    }
    #[test] fn allowed_cabin_events_not_driving_controls() {
        for e in ["cashdesk_changer_0_05","IBIS_1","cp_fahrerfenster_opn","bus_doorfront0","peca_1"] { assert!(allowed(e),"{e}"); }
        for e in ["engine_start","parking_brake_mouse","manual_1","accelerator","brake","steering","foo","cashdesk_\nfoo"] { assert!(!allowed(e),"{e}"); }
    }
}
