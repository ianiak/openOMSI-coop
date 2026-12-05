//! Cooperative Brazilian virtual fare. This stage does not render or move physical money.
use super::*;

/// Probability per new cash buyer, not a guaranteed ratio at each stop.
pub const ELECTRONIC_CHANCE: f64 = 0.30;

/// Choose a validator that the passenger can reach from the entrance and leave towards
/// their reserved place. Do not send a rider across disconnected sections.
pub(super) fn coop_card_stamper(cabin: &Cabin, from: Option<usize>, place: Option<usize>) -> Option<usize> {
    let from = from?;
    let place = place?;
    let origin = *cabin.graph.points.get(from)?;
    let connected = |a, b| a == b || cabin.route_next(a, b).is_some();
    cabin.stampers.iter().enumerate().filter_map(|(i, (node, _))| {
        let node = (*node)?;
        let pos = *cabin.graph.points.get(node)?;
        (connected(from, node) && connected(node, place)).then_some((i, (pos-origin).length_squared()))
    }).min_by(|a,b| a.1.total_cmp(&b.1)).map(|(i,_)|i)
}

pub const DENOMINATIONS: [u32; 12] = [5, 10, 25, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000];

#[derive(Debug, Clone)]
pub struct BrSale {
    pub passenger: u32,
    pub fare: u32,
    pub received: Option<u32>,
    pub given: u32,
    pub released: bool,
    original_price: f32,
}
impl BrSale {
    pub fn due(&self) -> Option<u32> { self.received.map(|v| v.saturating_sub(self.fare)) }
}
pub fn valid_fare(fare: u32) -> bool { (400..=880).contains(&fare) && fare % 10 == 0 }
fn units(cents: u32) -> f32 { cents as f32 / 100.0 }

/// Find a walkable node near the configured counter, reachable from every registered entrance
/// with a valid path point. Disconnected sections are rejected rather than teleporting riders.
pub fn virtual_desk_node(cabin:&Cabin, counter:Vec3)->Option<usize> {
    if !counter.is_finite() || counter.abs().max_element()>40.0 {return None;}
    let entries:Vec<_>=cabin.entries.iter().filter_map(|d|d.point).collect();
    if entries.is_empty() {return None;}
    let distance=|p:Vec3| (p.truncate()-counter.truncate()).length()+(p.z-(counter.z-1.0)).abs()*2.0;
    cabin.graph.points.iter().enumerate().filter(|(k,p)| distance(**p)<2.0 && entries.iter().all(|&e|e==*k || cabin.route_next(e,*k).is_some()))
        .min_by(|(_,a),(_,b)|distance(**a).total_cmp(&distance(**b))).map(|(k,_)|k)
}
impl PeopleSim {
    /// Read through an override, never rewrite the saved settings or their in-memory originals.
    pub fn effective_boarding(&self) -> &str {
        if self.coop_payment_active { "pay" } else { self.boarding.as_str() }
    }
    pub fn effective_exact_fare(&self) -> bool { !self.coop_payment_active && self.exact_fare }
    pub fn effective_no_ticket(&self) -> bool { !self.coop_payment_active && self.no_ticket }

    /// Consume the marker exactly once. Electronic fares are NOT cash or printed ticket sales.
    pub(super) fn record_coop_card(&mut self, i: usize) {
        let fare = self.pax_mut(i).and_then(|p| p.coop_card_fare.take());
        if let Some(fare) = fare {
            self.coop_card_count = self.coop_card_count.saturating_add(1);
            self.coop_card_cents = self.coop_card_cents.saturating_add(u64::from(fare));
            log::info!("Cooperativo: bilhete eletrônico validado ({} validações)", self.coop_card_count);
        }
    }
    pub fn set_coop_br_point(&mut self, counter:Vec3)->bool {
        if self.desk_busy.is_some() || self.coop_br_fare.is_some() {return false;}
        let Some(c)=self.player_cabin.as_ref() else {return false;};
        let Some(node)=virtual_desk_node(c,counter) else {return false;};
        self.coop_br_point=Some((node,counter));true
    }

    /// Changes only future transactions. Disable cancels an unapproved virtual sale and
    /// returns the rider to the original desk flow, rather than silently approving it.
    pub fn set_coop_br_fare(&mut self, fare: Option<u32>) -> bool {
        if let Some(fare) = fare {
            if !valid_fare(fare) { return false; }
            if self.coop_br_fare.is_none() && self.desk_busy.is_some() { return false; }
            if self.coop_br_fare.is_none() {
                // A previous native sale may have finished while its payment remained.
                if let Some(m) = self.money.as_mut() { m.clear(false); m.clear(true); }
            }
            self.coop_br_fare = Some(fare);
        } else {
            self.coop_br_fare = None;
            self.coop_br_physical = false;
            let custom=self.coop_br_point.take();
            if self.coop_br_sale.as_ref().is_some_and(|s| !s.released) {
                if let Some(s) = self.coop_br_sale.take() {
                    if let Some(i) = self.people.iter().position(|p| p.id == s.passenger) {
                        if let Some(p) = self.pax_mut(i) {
                            if matches!(p.sub, 4 | 5) {
                                p.price = s.original_price;
                                p.paid = 0.0;
                                p.sub = 3;
                                p.timer = 0.0;
                                p.reach = false;
                                p.talking = false;
                            }
                        }
                    }
                    if self.desk_busy == Some(s.passenger) {
                        self.desk_busy = None;
                        self.request = None;
                        self.paid = None;
                        self.change_due = None;
                    }
                }
            }
            if let Some((node,_))=custom {
                let released=self.coop_br_sale.as_ref().filter(|s|s.released).map(|s|s.passenger);
                // Do not leave an unapproved rider requesting a stock ticket at a virtual desk.
                let buses=self.last_buses.clone();
                if let Some(bn)=buses.iter().find(|b|b.id==BusId::Player) {
                    for i in 0..self.people.len() {
                        if released!=Some(self.people[i].id) && self.pax(i).is_some_and(|p|p.inside==Some(BusId::Player) && p.task==Task::InBusToPlace && p.ticket==TICKET_BUY && p.pt_target==Some(node) && p.sub<8) {
                            self.route_to_place(i,bn);
                            let p=self.pax_mut(i).unwrap();p.ticket=TICKET_NONE;p.coop_card_fare=None;p.sub=0;p.reach=false;p.talking=false;p.look_driver=false;
                        }
                    }
                }
            }
        }
        true
    }
    pub(super) fn start_coop_br_sale(&mut self, i: usize, fare: u32) {
        let passenger = self.people[i].id;
        let original_price = self.pax(i).unwrap().price;
        self.coop_br_sale = Some(BrSale { passenger, fare, received: None, given: 0, released: false, original_price });
        self.request = Some(("Tarifa brasileira".into(), units(fare)));
        self.pax_mut(i).unwrap().price = units(fare);
    }
    /// Native BRL tender model, not a guessed amount in Lua. Respect exact_fare; otherwise
    /// choose a payable exact amount or common cash notes, independently of the map's currency.
    pub(super) fn pay_coop_br_sale(&mut self, i: usize) {
        let Some(s) = self.coop_br_sale.as_ref() else { return; };
        let fare = s.fare;
        let mut options = vec![fare, fare];
        options.extend([500, 1000, 2000, 5000].into_iter().filter(|v| *v >= fare));
        let received = if self.effective_exact_fare() { fare } else { options[(self.rand() as usize) % options.len()] };
        self.coop_br_sale.as_mut().unwrap().received = Some(received);
        self.paid = Some((units(received), units(fare)));
        self.change_due = Some(units(received - fare));
        let p = self.pax_mut(i).unwrap();
        p.paid = units(received);
        p.sub = 5;
        p.reach = false;
        p.talking = false;
        p.look_driver = false;
        p.timer = 0.0;
    }
    fn coop_br_waiting(&self, passenger: u32) -> bool {
        self.desk_busy == Some(passenger) && self.people.iter().any(|person| {
            person.id == passenger && matches!(&person.state, State::Pax(p) if p.inside == Some(BusId::Player) && p.sub == 5)
        })
    }
    pub fn coop_br_coin(&mut self, passenger: u32, index: usize) -> bool {
        if !self.coop_br_waiting(passenger) { return false; }
        let Some(&value) = DENOMINATIONS.get(index) else { return false; };
        let Some(s) = self.coop_br_sale.as_mut() else { return false; };
        if self.desk_busy != Some(passenger) || s.passenger != passenger || s.released || !s.due().is_some_and(|due| s.given + value <= due) { return false; }
        s.given += value;
        true
    }
    pub fn coop_br_clear(&mut self, passenger: u32) -> bool {
        if !self.coop_br_waiting(passenger) { return false; }
        let Some(s) = self.coop_br_sale.as_mut() else { return false; };
        if self.desk_busy != Some(passenger) || s.passenger != passenger || s.released || s.received.is_none() { return false; }
        s.given = 0;
        true
    }
    /// Explicit, one-shot approval: never accept missing/excess change or an old passenger ID.
    pub fn coop_br_release(&mut self, passenger: u32) -> bool {
        if !self.coop_br_waiting(passenger) { return false; }
        let Some(s) = self.coop_br_sale.as_mut() else { return false; };
        if s.passenger != passenger || s.released || s.due() != Some(s.given) { return false; }
        s.released = true;
        true
    }
    /// A validated release records a ticketless fare, then follows the normal phase 8 path.
    pub(super) fn finish_coop_br_sale(&mut self, i: usize) {
        let Some(s) = self.coop_br_sale.as_ref() else { return; };
        if !s.released { return; }
        let fare = s.fare;
        self.fares_no_ticket += 1;
        self.ticket_cash += units(fare);
        self.ticket_points += 2;
        self.paid = None;
        self.change_due = Some(0.0);
        let p = self.pax_mut(i).unwrap();
        p.sub = 8;
        p.timer = 0.5;
        p.reach = false;
        p.talking = false;
        p.look_driver = false;
    }
}
