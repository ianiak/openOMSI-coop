//! Local experimental BRL drawer overlay; native fare remains authoritative on the driver.
use crate::App;
use glam::{DVec3, Mat4, Vec2, Vec3};
use omsi_geometry::MeshData;
use omsi_render::{AlphaMode, Renderer, Scene};
use omsi_sim::VehicleInstance;

const ASSETS: [&[u8]; 8] = [
    include_bytes!("coop_drawer_assets/c05.rgba"), include_bytes!("coop_drawer_assets/c10.rgba"),
    include_bytes!("coop_drawer_assets/c25.rgba"), include_bytes!("coop_drawer_assets/c50.rgba"),
    include_bytes!("coop_drawer_assets/c100.rgba"), include_bytes!("coop_drawer_assets/b2.rgba"),
    include_bytes!("coop_drawer_assets/b5.rgba"), include_bytes!("coop_drawer_assets/b10.rgba"),
];
const TEXTURE_NAMES: [&str; 8] = ["c05.png", "c10.png", "c25.png", "c50.png", "c100.png", "b2.png", "b5.png", "b10.png"];
fn texture_image(i: usize, bytes: &[u8]) -> omsi_texture::Image {
    let (width, height) = if i < 5 { (128u32, 128u32) } else { (128u32, 256u32) };
    for root in omsi_cfg::content_roots().iter().filter(|r| !omsi_cfg::is_sandbox(r)) {
        let rel = format!("plugins/cooperativo/textures/{}", TEXTURE_NAMES[i]);
        let Some(path) = omsi_plugin::resolve_path(root, &rel) else { continue; };
        let Ok(meta) = std::fs::metadata(&path) else { continue; };
        if !meta.is_file() || meta.len() > 2_000_000 { continue; }
        let Ok(data) = std::fs::read(&path) else { continue; };
        // Verify PNG signature and IHDR dimensions before decoding (bounded allocation).
        if data.len() < 33 || &data[..8] != b"\x89PNG\r\n\x1a\n" || &data[12..16] != b"IHDR"
            || data[16..20] != width.to_be_bytes() || data[20..24] != height.to_be_bytes() {
            log::warn!("Cooperativo: invalid external texture {}", path.display());
            continue;
        }
        if let Ok(mut img) = omsi_texture::decode_bytes(&data, &path) {
            if img.width == width && img.height == height && img.rgba.len() == (width * height * 4) as usize {
                img.has_alpha = false;
                log::info!("Cooperativo: external texture {}", path.display());
                return img;
            }
        }
        log::warn!("Cooperativo: cannot decode {}", path.display());
    }
    omsi_texture::Image { width, height, rgba: bytes.to_vec(), has_alpha: false }
}
#[derive(Clone, Copy, Debug)]
struct Group { pos: Vec3, gap: f32, scale: f32, yaw: f32 }
impl Group {
    fn parse(v: &[f32]) -> Option<Self> {
        if v.len()!=6 || v.iter().any(|v| !v.is_finite()) || v[..3].iter().any(|v|v.abs()>40.0)
            || !(0.0..=0.5).contains(&v[3]) || !(0.1..=3.0).contains(&v[4]) || v[5].abs()>360.0 { return None; }
        Some(Self { pos: Vec3::new(v[0],v[1],v[2]), gap:v[3], scale:v[4], yaw:v[5].to_radians() })
    }
    fn matrix(self, n: usize, width: f32, along: f32) -> Mat4 {
        Mat4::from_translation(self.pos) * Mat4::from_rotation_z(self.yaw)
            * Mat4::from_translation(Vec3::new(n as f32 * (width*self.scale+self.gap), along*self.scale, 0.0))
            * Mat4::from_scale(Vec3::splat(self.scale))
    }
}
#[derive(Clone, Copy, Debug)]
struct Setup { coins: Group, bills: Group, passenger: Option<u32>, owner: u32 }
#[derive(Clone, Copy, Debug)]
pub(crate) struct Placement {pub origin:DVec3,pub transform:Mat4,pub original:usize,pub partial:bool}
// Source bounds in game coordinates (O3D uses Y up, Z forward).
const SOURCE_CENTER:Vec3=Vec3::new(0.478566,2.878445,2.224698);
const SOURCE_EXTENT:Vec3=Vec3::new(0.410224,0.565119,0.121670);
pub(crate) fn fit_drawer(lo:Vec3,hi:Vec3,flip:bool)->Option<Mat4>{
    let e=hi-lo;
    if !lo.is_finite() || !hi.is_finite() || e.x<0.12 || e.y<0.12 || e.z<0.015 || e.x>1.0 || e.y>1.0 || e.z>0.45 {return None;}
    let sideways=e.x>e.y;
    let angle=(if sideways {std::f32::consts::FRAC_PI_2} else {0.0})+(if flip {std::f32::consts::PI} else {0.0});
    let size=if sideways {Vec3::new(e.y,e.x,e.z)} else {e};
    let center=Vec3::new((lo.x+hi.x)*0.5,(lo.y+hi.y)*0.5,lo.z);
    Some(Mat4::from_translation(center)*Mat4::from_rotation_z(angle)*Mat4::from_scale(size/SOURCE_EXTENT)*Mat4::from_translation(-SOURCE_CENTER))
}
fn fitted_money()->Vec<(usize,f32,Mat4)> {
    let mut v=Vec::new();
    // Six wells on the right: 5c+10c, 25c+50c, R$1, R$2, R$5, R$10.
    // Keep the denomination order identical to the manual layout (and hit testing).
    for (i,y) in [2.656,2.688,2.739,2.771,2.836].into_iter().enumerate() {
        for x in [0.530,0.570,0.610] {
            v.push((i,0.0,Mat4::from_translation(Vec3::new(x,y,2.2535))));
        }
    }
    for (i,y) in [2.911,2.990,3.083].into_iter().enumerate() {
        v.push((i+5,0.0,Mat4::from_translation(Vec3::new(0.570,y,2.2535))
            *Mat4::from_rotation_z(std::f32::consts::FRAC_PI_2)*Mat4::from_scale(Vec3::splat(0.82))));
    }
    v
}
#[derive(Default)]
pub(crate) struct Drawer { scene: u64, setup: Option<Setup>, instances: Vec<(usize,usize,f32)>, clicks: std::collections::VecDeque<(u32,usize)>, box_instance:Option<usize>, lid_instance:Option<usize>, replacement:Option<Placement>, replacement_requested:bool, pub(crate) gesture: Option<crate::coop_switch::Gesture> }
impl Drawer {
    fn clear(&mut self) { self.setup=None; self.clicks.clear(); }
    fn matrices(s: Setup) -> Vec<(usize,f32,Mat4)> {
        let mut v=Vec::new();
        for n in 0..5 { for j in 0..3 { let a=j as f32*0.031; v.push((n,a,s.coins.matrix(n,0.028,a))); } }
        for n in 0..3 { v.push((n+5,0.0,s.bills.matrix(n,0.064,0.0))); }
        v
    }
    pub(crate) fn sync(&mut self, bus: Option<(u32,&VehicleInstance)>, requested:bool, local:Option<Placement>, shared:Option<Placement>, shared_light:f32, r:&Renderer, scene:&mut Scene) {
        if self.scene!=scene.serial { self.scene=scene.serial; self.instances.clear(); self.clicks.clear(); self.box_instance=None; self.lid_instance=None; self.replacement=None; }
        let current=self.setup.zip(bus).filter(|(s,(id,_))|s.owner==*id);
        self.replacement_requested=requested;
        self.replacement=None;
        let frame=if current.is_some() && requested {local} else {shared};
        let fitting=frame.is_some();
        let drawable=fitting || (current.is_some() && !requested);
        if drawable {
            let (origin,rot,light,matrices)=if let Some(p)=frame {
                (p.origin,p.transform,current.map_or(shared_light,|(_,(_,b))|b.interior_light()*0.5),fitted_money())
            } else if let Some((s,(_,b)))=current {
                (b.position,b.body_rotation(),b.interior_light()*0.5,Self::matrices(s))
            } else {return;};
            if fitting && self.box_instance.is_none() {
                // Assets are bundled at build time; do not read arbitrary paths from peers.
                if let Ok(o)=omsi_o3d::parse_o3d(include_bytes!("coop_drawer_assets/interior_caixadin.o3d")) {
                    let mesh=omsi_geometry::mesh_from_o3d(&o);
                    if !mesh.indices.is_empty() {
                        let img=omsi_texture::decode_bytes(include_bytes!("coop_drawer_assets/detalhes03.png"),std::path::Path::new("detalhes03.png")).ok();
                        let tex=img.as_ref().map(|i|r.add_texture(scene,i,true));
                        let mat=r.add_material(scene,tex,AlphaMode::Opaque,if tex.is_some(){[1.0;4]}else{[0.32,0.32,0.32,1.0]},false);
                        let m=r.add_mesh(scene,&mesh);
                        self.box_instance=Some(r.add_instance(scene,m,origin,rot,vec![mat]));
                        // The original left-hand cover shares the box coordinate system and material.
                        if let Ok(lid)=omsi_o3d::parse_o3d(include_bytes!("coop_drawer_assets/interior_tampa2.o3d")) {
                            let lid_mesh=omsi_geometry::mesh_from_o3d(&lid);
                            if !lid_mesh.indices.is_empty() {
                                let lm=r.add_mesh(scene,&lid_mesh);
                                self.lid_instance=Some(r.add_instance(scene,lm,origin,rot,vec![mat]));
                            }
                        }
                    }
                }
            }
            let show=!fitting || self.box_instance.is_some();
            if self.instances.is_empty() {
                let mut resources=Vec::new();
                for (i,bytes) in ASSETS.iter().enumerate() {
                    let img=texture_image(i,bytes);let tex=r.add_texture(scene,&img,true);
                    let mat=r.add_material(scene,Some(tex),AlphaMode::Opaque,[1.0;4],false);
                    let mesh=r.add_mesh(scene,&cash_mesh(i<5));resources.push((mesh,mat));
                }
                for (idx,a,_) in &matrices {let (mesh,mat)=resources[*idx];let inst=r.add_instance(scene,mesh,DVec3::ZERO,Mat4::IDENTITY,vec![mat]);self.instances.push((inst,*idx,*a));}
            }
            for ((inst,_,_),(_,_,local)) in self.instances.iter().zip(matrices) {
                r.set_transform(scene,*inst,origin,rot*local);r.set_interior(scene,*inst,light);r.set_params(scene,*inst,&[],show,&[]);
            }
            if let Some(inst)=self.lid_instance {
                if fitting && show {
                    r.set_transform(scene,inst,origin,rot);
                    r.set_interior(scene,inst,light);
                    r.set_params(scene,inst,&[],true,&[]);
                } else {r.set_params(scene,inst,&[],false,&[]);}
            }
            if let Some(inst)=self.box_instance {
                if let Some(p)=frame {
                    r.set_transform(scene,inst,origin,rot);r.set_interior(scene,inst,light);r.set_params(scene,inst,&[],true,&[]);
                    // Hide only after replacement is drawable. Normal vehicle rendering restores it when disabled.
                    if !p.partial {if let Some(i)=scene.instances.get(p.original) {let (alpha,uv)=(i.slot_alpha.clone(),i.slot_uv.clone());r.set_params(scene,p.original,&alpha,false,&uv);}}
                    if current.is_some() && requested {self.replacement=Some(p);}
                } else {r.set_params(scene,inst,&[],false,&[]);}
            }
        } else {
            for (inst,_,_) in &self.instances {r.set_params(scene,*inst,&[],false,&[]);}
            if let Some(inst)=self.box_instance {r.set_params(scene,inst,&[],false,&[]);}
            if let Some(inst)=self.lid_instance {r.set_params(scene,inst,&[],false,&[]);}
        }
        if current.is_none() && self.setup.is_some(){self.clear();}
    }
    pub(crate) fn box_drawn(&self,scene:&Scene)->bool {self.box_instance.and_then(|i|scene.instances.get(i)).is_some_and(|i|i.visible)}
    fn target(&self, owner:u32, bus:&VehicleInstance, origin:DVec3, direction:Vec3) -> Option<(Option<u32>,usize)> {
        if self.instances.is_empty() { return None; }
        let s=self.setup.filter(|s|s.owner==owner)?;
        let passenger=s.passenger;
        let (base,rot,matrices)=if self.replacement_requested {
            let p=self.replacement?;(p.origin,p.transform,fitted_money())
        } else {(bus.position,bus.body_rotation(),Self::matrices(s))};
        let o=(origin-base).as_vec3();
        let mut best:Option<(f32,usize)>=None;
        for (i,_,local) in matrices {
            let inv=(rot*local).inverse();
            let a=inv.transform_point3(o);let d=inv.transform_vector3(direction.normalize_or_zero());
            if d.z.abs()<0.00001 { continue; }
            let t=(0.002-a.z)/d.z; if !(0.0..=2.0).contains(&t) {continue;}
            let p=a+d*t;
            let hit=if i<5 {p.truncate().length_squared()<=0.014*0.014} else {p.x.abs()<=0.032 && p.y.abs()<=0.070};
            if hit && best.is_none_or(|b|t<b.0) {best=Some((t,i));}
        }
        best.map(|(_,i)|(passenger,i))
    }
    fn hit(&mut self, owner:u32, bus:&VehicleInstance, origin:DVec3, direction:Vec3) -> bool {
        if let Some((passenger,index))=self.target(owner,bus,origin,direction) {
            if let Some(p)=passenger { if self.clicks.len()<16 { self.clicks.push_back((p,index)); } }
            true
        } else { false }
    }
}
fn cash_mesh(coin:bool)->MeshData {
    let mut m=MeshData::default();
    if coin {
        // Cylinder top and edge, textured with a simplified denomination marker.
        let n=32u32; let radius=0.014;
        m.positions.push(Vec3::new(0.0,0.0,0.002));m.normals.push(Vec3::Z);m.uvs.push(Vec2::splat(0.5));
        for i in 0..n { let t=i as f32*std::f32::consts::TAU/n as f32;let (s,c)=t.sin_cos();m.positions.push(Vec3::new(c*radius,s*radius,0.002));m.normals.push(Vec3::Z);m.uvs.push(Vec2::new(0.5+c*0.5,0.5-s*0.5)); }
        for i in 0..n {m.indices.extend([0,1+i,1+(i+1)%n]);}
        for i in 0..n {let j=(i+1)%n;let a=m.positions[(1+i) as usize];let b=m.positions[(1+j) as usize];let k=m.positions.len() as u32;let normal=Vec3::new(a.x+b.x,a.y+b.y,0.0).normalize_or_zero();m.positions.extend([a,b,Vec3::new(b.x,b.y,0.0),Vec3::new(a.x,a.y,0.0)]);m.normals.extend([normal;4]);m.uvs.extend([Vec2::new(0.05,0.05);4]);m.indices.extend([k,k+1,k+2,k,k+2,k+3]);}
    } else {
        // Long axis follows the coin slots (Y), not a horizontal banknote row.
        m.positions=vec![Vec3::new(-0.032,-0.070,0.002),Vec3::new(0.032,-0.070,0.002),Vec3::new(0.032,0.070,0.002),Vec3::new(-0.032,0.070,0.002)];
        m.normals=vec![Vec3::Z;4];m.uvs=vec![Vec2::new(0.0,1.0),Vec2::new(1.0,1.0),Vec2::new(1.0,0.0),Vec2::ZERO];m.indices=vec![0,1,2,0,2,3];
    }
    m.ranges.push((0,m.indices.len() as u32,0));m
}
fn owner(app:&App)->Option<u32> {
    let id=app.net.inside_remote?; let me=app.net.lan.as_ref()?.my_id;
    (app.view=="foot" && app.net.conductors.get(&id)==Some(&me)).then_some(id)
}
pub(crate) fn active_owner(app:&App)->Option<u32> {owner(app)}
pub(crate) fn model(app:&App)->Option<String> {
    let v=app.net.remotes.remotes.get(&owner(app)?)?.vehicle();
    Some(v.ty.def.path.strip_prefix(&app.args.root).unwrap_or(&v.ty.def.path).to_string_lossy().replace('\\',"/"))
}
// Adjustable initial placement (metres). The user still aligns the preview with the counter.
const DRAWER_FORWARD: f32 = 0.55;
const DRAWER_HEIGHT: f32 = 1.00;
const DRAWER_SEATED_EYE_DROP: f32 = 0.35;
pub(crate) fn origin(app:&App)->Option<String> {
    let v=app.net.remotes.remotes.get(&owner(app)?)?.vehicle();
    let f=app.session.on_foot.as_ref()?;
    let eye=f.eye_aboard()?;
    let inv=v.body_rotation().inverse();
    let yaw=f.yaw.to_radians();
    let forward=inv.transform_vector3(Vec3::new(yaw.sin(),yaw.cos(),0.0));
    let forward=Vec3::new(forward.x,forward.y,0.0).normalize_or_zero();
    let mut p=inv.transform_point3(((if f.seat.is_some() {eye} else {f.pos})-v.position).as_vec3());
    p+=forward*DRAWER_FORWARD;
    p.z+=if f.seat.is_some() {-DRAWER_SEATED_EYE_DROP} else {DRAWER_HEIGHT};
    if !p.is_finite() || p.abs().max_element()>39.0 {return None;}
    Some(format!("{:.3},{:.3},{:.3}",p.x,p.y,p.z))
}
pub(crate) fn set(app:&mut App, cfg:&str)->bool {
    if cfg.is_empty() {app.gfx.coop_drawer.clear();return true;}
    if cfg.len()>512 {return false;}
    let Some(id)=owner(app) else {app.gfx.coop_drawer.clear();return false;};
    let mut fields=cfg.split(',');let Some(passenger)=fields.next().and_then(|x|x.parse::<i64>().ok()) else {return false;};
    let Ok(v)=fields.map(str::parse::<f32>).collect::<Result<Vec<_>,_>>() else {return false;};
    if v.len()!=12 {return false;} let (Some(coins),Some(bills))=(Group::parse(&v[..6]),Group::parse(&v[6..])) else {return false;};
    let passenger=u32::try_from(passenger).ok();
    if app.gfx.coop_drawer.setup.is_some_and(|s|s.owner!=id || s.passenger!=passenger) {app.gfx.coop_drawer.clicks.clear();}
    app.gfx.coop_drawer.setup=Some(Setup {coins,bills,passenger,owner:id});true
}
pub(crate) fn payment_point(app:&App)->Option<String> {
    let id=owner(app)?;
    let v=app.net.remotes.remotes.get(&id)?.vehicle();
    let s=app.gfx.coop_drawer.setup.filter(|s|s.owner==id)?;
    let e=&app.gfx.sim_view.lan.coop_mesh;
    let world=if e.replacement_requested() {
        let section=e.replacement_section()?;
        let instances=app.gfx.sim_view.lan.coop_instances(id,section)?;
        let p=e.replacement_frame(id,v,instances,app.scene.as_ref()?)?;
        p.origin+p.transform.transform_point3(Vec3::new(0.478566,2.878445,2.346368)).as_dvec3()
    } else {v.position+v.body_rotation().transform_point3(s.coins.pos).as_dvec3()};
    let cabin=app.session.humans.as_ref()?.coop_world_to_cabin(omsi_sim::people::BusId::Ai(crate::humans::remote_bus_id(id)),world)?;
    if !cabin.is_finite() || cabin.abs().max_element()>40.0 {return None;}
    Some(format!("{:.3},{:.3},{:.3}",cabin.x,cabin.y,cabin.z))
}
pub(crate) fn take_click(app:&mut App)->Option<String> {
    owner(app)?;app.gfx.coop_drawer.clicks.pop_front().map(|(p,i)|format!("{p},{i}"))
}
pub(crate) fn mouse(app:&mut App)->bool {
    if app.menus.game_menu.is_some() || app.input.mouse_look {return false;}
    if crate::coop_mesh::mouse(app) { return true; }
    let Some(id)=owner(app) else {return false;};let Some((o,d,_))=app.cursor_ray_now() else {return false;};
    let Some(v)=app.net.remotes.remotes.get(&id) else {return false;};
    if app.gfx.coop_drawer.hit(id,v.vehicle(),o,d) { return true; }
    crate::coop_switch::mouse(app)
}
/// Pure hit test shared by the pointing-hand cursor and the denomination tooltip.
/// Never enqueues a payment.
fn hover_target(app: &App) -> Option<usize> {
    if app.menus.game_menu.is_some() || app.input.mouse_look
        || app.input.cursor_hidden.is_some() || app.xr.vr_nav_edit.is_some() {
        return None;
    }
    let id = owner(app)?;
    if let Some(p) = app.integrations.plugins.as_ref() {
        let ui = p.ui.borrow();
        let (x, y) = app.input.cursor;
        let panels = &app.integrations.plugin_panels;
        if (ui.focused() && panels.press_at(&ui, x, y).is_some())
            || panels.grabs_at(&ui, x, y) {
            return None;
        }
    }
    let (o, d, _) = app.cursor_ray_now()?;
    let v = app.net.remotes.remotes.get(&id)?;
    app.gfx.coop_drawer.target(id, v.vehicle(), o, d).map(|(_, i)| i)
}
pub(crate) fn hover(app: &App) -> bool {
    crate::coop_mesh::editing(app) || hover_target(app).is_some()
}
pub(crate) fn hover_label(app: &App) -> Option<&'static str> {
    const LABELS: [&str; 8] = ["5c", "10c", "25c", "50c", "R$1", "R$2", "R$5", "R$10"];
    if crate::coop_mesh::editing(app) { return None; }
    LABELS.get(hover_target(app)?).copied()
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn replacement_fits_bounds() {
        for hi in [Vec3::new(0.4,0.56,0.12),Vec3::new(0.56,0.4,0.12)] {
            for flip in [false,true] {
                let m=fit_drawer(Vec3::ZERO,hi,flip).unwrap();
                let center=m.transform_point3(SOURCE_CENTER);
                assert!((center-Vec3::new(hi.x*0.5,hi.y*0.5,0.0)).length()<0.00001);
            }
        }
        assert!(fit_drawer(Vec3::ZERO,Vec3::splat(4.0),false).is_none());
        assert_eq!(fitted_money().len(),18);
    }
    #[test] fn compact_drawer_money_is_on_uncovered_side() {
        let money=fitted_money();
        assert_eq!(money.len(),18);
        let mut bounds=Vec::new();
        for (i,_,m) in money {
            let (w,h)=if i<5 {(0.014,0.014)} else {(0.032,0.070)};
            let mut lo=Vec3::splat(f32::INFINITY);
            let mut hi=Vec3::splat(f32::NEG_INFINITY);
            for x in [-w,w] {for y in [-h,h] {
                let p=m.transform_point3(Vec3::new(x,y,0.002));
                lo=lo.min(p); hi=hi.max(p);
            }}
            assert!(lo.x>0.510396 && hi.x<0.633 && lo.y>2.638 && hi.y<3.112);
            for (a,b) in &bounds {
                let a:&Vec3=a; let b:&Vec3=b;
                assert!(hi.x<=a.x || lo.x>=b.x || hi.y<=a.y || lo.y>=b.y);
            }
            bounds.push((lo,hi));
        }
    }
    #[test] fn cooperative_drawer_layout() {
        let g=Group::parse(&[0.0,0.0,1.0,0.01,1.0,0.0]).unwrap();
        let v=Drawer::matrices(Setup{coins:g,bills:g,passenger:Some(1),owner:2}); assert_eq!(v.len(),18);
        assert_eq!(v[15].0,5);assert_eq!(v[17].0,7);assert!(v[16].2.transform_point3(Vec3::ZERO).x>0.06);
        assert!(Group::parse(&[f32::NAN,0.0,0.0,0.0,1.0,0.0]).is_none());
        assert!(Group::parse(&[0.0,0.0,0.0,0.0,0.0,0.0]).is_none());
        for coin in [true,false] {let m=cash_mesh(coin);assert_eq!(m.positions.len(),m.normals.len());assert_eq!(m.positions.len(),m.uvs.len());assert!(m.indices.iter().all(|i|(*i as usize)<m.positions.len()));}
    }
}
