// UglyMesh router box: a GL.iNet Beryl AX (GL-MT3000) board out of its case, with its fan and heatsinks, a DC-DC
// converter fed by an XT60, and three SMA antennas on top.
//
// Printed parts:
//   base   - flat baseplate: standoffs for the router board, a pocket for the DC-DC (one M3 screw through its hole),
//            flanges with M3 mounting holes on the left and right. M3 screws from below go up into the shell's columns.
//   shell  - four walls, open at the top and bottom: the router's USB-A, RJ45s and the XT60 in the front wall, vent slots
//            in the side walls, M3 columns outside the corners and where the two covers meet.
//   grill  - front cover, over the router: a grill over the fan (it draws air in from the top and blows it through the
//            heatsink and out of the side vents), a locating lip inside the walls.
//   antcap - rear cover, a truncated pyramid: three SMA bulkheads, the middle one in the flat top, the outer two in the
//            side faces, which slope at ant_tilt, so each stands square to its face. Each bulkhead sits at the floor of
//            a pocket deep enough to hide its nut and the base of the antenna's nut.
// Every M3 screw goes into a heat-set insert: both ends of each column, the router's standoffs, the DC-DC's standoff.
//
// Coordinates: X to the right seen from the front, Y back (inner face of the front wall at Y=0), Z up from the
// base's top face. The router board's port edge faces the front wall; the DC-DC and XT60 sit to its right.
// All sizes are measured on the boards (Nov 2026) unless a comment says otherwise.
//
// One part:   openscad -D 'part="shell"' -o shell.stl meshbox.scad      (render.sh does all of them)
// part = "assembly" | "base" | "shell" | "grill" | "antcap"
part    = "assembly";
explode = 0;          // assembly only: pull the parts apart by this many mm

/* [Enclosure] */
wall    = 2.2;
base_t  = 3;
cover_t = 2.5;
boss_d  = 8;          // M3 columns outside the walls
ins_d   = 4.0;        // M3 heat-set insert: hole diameter, and
ins_l   = 5.7;        // its length (MEASURE both: check the inserts' own recommended hole)
head_d  = 6.5;        // M3 heads under the base sink into it: button heads (1.65 mm tall)
head_h  = 1.8;
gap     = 1.5;        // around the router board
top_gap = 3;          // above the fan / tallest heatsink, under the grill
fl_w    = 12;         // mounting lips, left and right: how far they stand out of the plate
fl_root = 22;         // a lip's length along the plate edge, where it joins the plate
fl_hole = 3.4;        // M3
fl_y    = [12, -12];  // flange hole Y positions (negative: from the rear)

/* [Router board: Beryl AX without its case] */
pcb      = [99, 71];  // along the port edge (X), port edge to the opposite edge (Y) (measured)
pcb_t    = 1.3;       // (measured)
jack_out = 3;         // how far the port fronts stick out past the board's port edge (measured)
so       = 5;         // standoff height: room under the board (measured)
above    = 23;        // board top to the top of the tallest part, fan or heatsink (measured)
// mounting hole centres, [X along the port edge from its left end, Y back from the port edge] (measured)
pcb_holes = [[9, 9], [89, 9], [9, 59], [89, 59]];   // rear pair 1 mm forward of the measured 60 (first print)
                      // the board's holes are 3.3 mm: M3 screws into inserts in the standoffs
// Front ports: [left, right] from the board's left end, [bottom, top] above the board's top face (measured), and
// the margin around them for the plug: the socket stops 0.5 mm behind the wall, so the plug's moulding goes in a bit.
// The USB-C power socket stays covered: the DC-DC feeds the board inside.
ports = [
    [[18, 23.6], [0, 14], 1.5],    // USB-A, standing upright
    [[34.4, 65], [0, 13], 0.4],    // the two RJ45s, one opening
];
// the fan: [X0, X1, Y0, Y1] on the board, 42 x 42 mm, 26 mm from the left end, 16 mm from the port edge (measured);
// the grill goes over it
grill_area = [26, 68, 16, 58];

/* [Power: DC-DC and XT60] */
dcdc     = [23, 45, 6];   // width (X), length (Y), height with its parts (measured 44; +1 mm after the first print)
dc_hole  = 2 + 3.5/2;     // one 3.5 mm hole, centred across the rear 23 mm end, its edge 2 mm from that end (measured)
dc_front = 1.5;           // extra room in front of the DC-DC: the pocket's front wall moved forward (first print)
dc_lift  = 4;             // the DC-DC sits on a standoff at the hole (tall enough for an insert) and a rib at the other end
xt60_body  = [8.4, 16.4]; // panel cut (X, Z): mounted upright, the flange holes one above the other
xt60_holes = 21;          // M2.5 self-tapping into the wall (as the uglyhat's XT60)
xt60_depth = 11;          // body and solder cups inside the wall

/* [Antennas: SMA bulkheads in the rear cover, a "turtle"] */
// The rear cover is a truncated pyramid: a flat top for the middle antenna, left and right faces sloped at ant_tilt
// for the outer two, so every antenna stands square to its face. Each antenna screws onto a bulkhead sunk in a pocket:
// the bulkhead's nut and the bottom of the antenna's nut sit below the surface, out of the way in a crash.
ant_tilt  = 20;       // outer antennas lean outward this much from vertical; the side faces slope the same
ant_dx    = 40;       // outer antennas, X from the middle one
ant_depth = 28;       // the rear cover's depth (Y), inside the walls
rear_room = 19;       // from the board's rear edge to the rear wall: three pigtails and the SMA bodies
cap_top_w = 40;       // width of the flat top
cap_skirt = 4;        // height of the cover's left and right edges above the walls
cap_t     = 2.5;      // shell thickness; inside, the side slopes are solid where a 45° roof would not reach (prints without supports)
cap_chamf = 6;        // 45° chamfer along the top's rear edge
ant_nut   = 13;       // the antenna's nut (measured)
ant_pocket = ant_nut + 3;     // pocket around it
ant_recess = 7;       // pocket depth: the bulkhead's nut and washer (~3 mm) plus ~4 mm of the antenna's nut
sma_fit   = 0.3;              // printed holes come out small
sma_d     = 6.25 + sma_fit;   // thread diameter (measured)
sma_flat  = 5.8 + sma_fit;    // across the anti-rotation flats (measured); 0 for a plain round hole
sma_panel = 3;        // thickness the bulkhead clamps at the pocket's floor: its 10 mm thread (measured) = 3 panel +
                      // ~3 nut and washer + ~4 for the antenna
sma_boss  = ant_pocket + 5;   // solid around each pocket
sma_under = 11;       // room under the seat for the bulkhead's body or hex

$fn = 40;

// ---- derived layout
m3 = 3.4; m25_tap = 2.1;
module insert(h = ins_l + 0.5) translate([0, 0, -h]) cylinder(d = ins_d, h = h + 0.01);   // pocket below a top face at Z=0
z_pcb = so + pcb_t;                     // board top
bx0  = gap;                             // board's left end
by0  = jack_out + 0.5;                  // board's port edge
dcx  = bx0 + pcb[0] + gap + 2;          // DC-DC pocket, inside its rim
dcy  = xt60_depth + 2;
dc_hole_xy = [dcx + dcdc[0]/2, dcy + dcdc[1] - dc_hole];
in_W = dcx + dcdc[0] + 2;
in_D = by0 + pcb[1] + rear_room;
in_H = z_pcb + above + top_gap;
y_split = in_D - ant_depth;             // where the grill and the antenna cover meet
o    = wall + 1;                        // column centres, outward from the inner faces
boss_pts  = [[-o, -o], [in_W + o, -o], [-o, in_D + o], [in_W + o, in_D + o],
             [-o, y_split - 5], [in_W + o, y_split - 5], [-o, y_split + 5], [in_W + o, y_split + 5]];
grill_pts = [boss_pts[0], boss_pts[1], boss_pts[4], boss_pts[5]];
cap_pts   = [boss_pts[2], boss_pts[3], boss_pts[6], boss_pts[7]];
x_xt60 = dcx + dcdc[0]/2;
z_xt60 = in_H/2;
z_cover = in_H + cover_t;               // top of the grill
// the turtle: X profile (left and right slopes), Y profile (front face upright, rear top edge chamfered); Z from in_H
cap_x0 = -wall; cap_x1 = in_W + wall; cap_xc = in_W/2;
cap_y0 = y_split + 0.3; cap_y1 = in_D + wall;
cap_rise = (cap_xc - cap_x0 - cap_top_w/2)*tan(ant_tilt);
cap_H  = cap_skirt + cap_rise;          // top face above the walls
ant_y  = (cap_y0 + cap_y1 - cap_chamf)/2;   // centred on the flat top's depth
function ant_x(i) = cap_xc + (i - 1)*ant_dx;
function ant_a(i) = (i - 1)*ant_tilt;   // rotation about Y: +a leans the top toward +X
function cap_z(x) = in_H + cap_H - max(0, abs(x - cap_xc) - cap_top_w/2)*tan(ant_tilt);   // outer surface height
plate_x0 = -o - boss_d/2;           // the plate under the shell, out to the columns
plate_x1 = in_W + o + boss_d/2;
base_x0 = plate_x0 - fl_w;          // with the lips
base_x1 = plate_x1 + fl_w;
base_y0 = -o - boss_d/2;
base_y1 = in_D + o + boss_d/2;
fl_pts  = [for (x = [base_x0 + fl_w/2, base_x1 - fl_w/2], y = fl_y) [x, y < 0 ? base_y1 + y : base_y0 + y]];

module rrect(x0, y0, x1, y1, r) translate([x0 + r, y0 + r]) offset(r = r) square([x1 - x0 - 2*r, y1 - y0 - 2*r]);
module at(pts) for (p = pts) translate([p[0], p[1], 0]) children();
module box_y(w, h, d, r = 1) hull()      // rounded opening through a wall that faces Y; centred on X and Z
    for (sx = [-1, 1], sz = [-1, 1]) translate([sx*(w/2 - r), 0, sz*(h/2 - r)]) rotate([-90, 0, 0]) cylinder(r = r, h = d);
module sma_hole(h) intersection() {
    cylinder(d = sma_d, h = h);
    if (sma_flat > 0) translate([-sma_flat/2, -sma_d, 0]) cube([sma_flat, 2*sma_d, h]);
}
// frame at the top face of antenna i's boss: local Z along the antenna
// frame on the turtle's surface at antenna i: local Z along the antenna, Z=0 on the surface
module ant_frame(i) translate([ant_x(i), ant_y, cap_z(ant_x(i))]) rotate([0, ant_a(i), 0]) children();
module along_y(y0, y1) translate([0, y1, 0]) rotate([90, 0, 0]) linear_extrude(y1 - y0) children();   // 2D (x, z) -> Y
module along_x(x0, x1) translate([x0, 0, 0]) rotate([90, 0, 90]) linear_extrude(x1 - x0) children(); // 2D (y, z) -> X
module cap_xz() polygon([[cap_x0, 0], [cap_x1, 0], [cap_x1, cap_skirt], [cap_xc + cap_top_w/2, cap_H],
                         [cap_xc - cap_top_w/2, cap_H], [cap_x0, cap_skirt]]);
module cap_yz() polygon([[cap_y0, 0], [cap_y1, 0], [cap_y1, cap_H - cap_chamf], [cap_y1 - cap_chamf, cap_H], [cap_y0, cap_H]]);
module cap_solid() translate([0, 0, in_H]) intersection() {
    along_y(cap_y0, cap_y1) cap_xz();
    along_x(cap_x0, cap_x1) cap_yz();
}
module cap_hollow() translate([0, 0, in_H]) intersection() {   // open at the bottom; roofs no flatter than 45°
    along_y(cap_y0 - 1, cap_y1 + 1) intersection() {
        union() {
            offset(delta = -cap_t) cap_xz();
            translate([cap_x0 + cap_t, -1]) square([cap_x1 - cap_x0 - 2*cap_t, cap_t + 1]);
        }
        h = cap_H - cap_t; a = cap_top_w/2 - cap_t;
        polygon([[cap_xc - a - h - 1, -1], [cap_xc - a, h], [cap_xc + a, h], [cap_xc + a + h + 1, -1]]);
    }
    along_x(cap_x0 - 1, cap_x1 + 1) union() {
        offset(delta = -cap_t) cap_yz();
        translate([cap_y0 + cap_t, -1]) square([cap_y1 - cap_y0 - 2*cap_t, cap_t + 1]);
    }
}
module walls_plan() difference() {
    rrect(-wall, -wall, in_W + wall, in_D + wall, 1);
    square([in_W, in_D]);
}
module cover_plan(y0, y1, pts) union() {
    translate([-wall, y0]) square([in_W + 2*wall, y1 - y0]);
    for (p = pts) translate(p) circle(d = boss_d);
}

// ---- parts
module base() difference() {
    union() {
        translate([0, 0, -base_t]) linear_extrude(base_t) {
            rrect(plate_x0, base_y0, plate_x1, base_y1, 5);
            for (p = fl_pts) hull() {   // a lip round each mounting hole, widening into the plate
                translate(p) circle(d = fl_w);
                r0 = max(base_y0 + 5, p[1] - fl_root/2);   // stay clear of the plate's rounded corner
                r1 = min(base_y1 - 5, p[1] + fl_root/2);
                translate([p[0] < plate_x0 ? plate_x0 : plate_x1 - 1, r0]) square([1, r1 - r0]);
            }
        }
        difference() {   // locating rim inside the walls
            linear_extrude(1.5) translate([0.3, 0.3]) square([in_W - 0.6, in_D - 0.6]);
            translate([0, 0, -1]) linear_extrude(3) translate([1.5, 1.5]) square([in_W - 3, in_D - 3]);
            at(boss_pts) translate([0, 0, -1]) cylinder(d = boss_d + 0.6, h = 3);
        }
        at([for (h = pcb_holes) [bx0 + h[0], by0 + h[1]]]) cylinder(d = 7.5, h = so);
        difference() {   // DC-DC pocket rim
            translate([dcx - 1.6, dcy - dc_front - 1.6, 0]) cube([dcdc[0] + 3.2, dcdc[1] + dc_front + 3.2, dc_lift + 2]);
            translate([dcx - 0.4, dcy - dc_front - 0.4, -1]) cube([dcdc[0] + 0.8, dcdc[1] + dc_front + 0.8, dc_lift + 4]);
        }
        translate([dc_hole_xy[0], dc_hole_xy[1], 0]) cylinder(d = 7.5, h = dc_lift);   // under the DC-DC's hole
        translate([dcx + 3, dcy + 1, 0]) cube([dcdc[0] - 6, 2, dc_lift]);                // rest for its other end
    }
    translate([dc_hole_xy[0], dc_hole_xy[1], dc_lift]) insert();
    at(boss_pts) {
        translate([0, 0, -base_t - 1]) cylinder(d = m3, h = base_t + 2);
        translate([0, 0, -base_t - 0.01]) cylinder(d = head_d, h = head_h);   // head sinks into the underside
    }
    at(fl_pts) translate([0, 0, -base_t - 1]) cylinder(d = fl_hole, h = base_t + 2);
    at([for (h = pcb_holes) [bx0 + h[0], by0 + h[1]]]) translate([0, 0, so]) insert();
}
// opening for port p in the front wall's plane: centred on X and Z
function port_c(p) = [bx0 + (p[0][0] + p[0][1])/2, z_pcb + (p[1][0] + p[1][1])/2];
function port_s(p) = [p[0][1] - p[0][0] + 2*p[2], p[1][1] - p[1][0] + 2*p[2]];

module shell() difference() {
    union() {
        linear_extrude(in_H) walls_plan();
        at(boss_pts) cylinder(d = boss_d, h = in_H);
    }
    at(boss_pts) {   // an insert at each end: base screws from below, cover screws from above
        translate([0, 0, -1]) cylinder(d = m3, h = in_H + 2);
        translate([0, 0, in_H]) insert();
        rotate([180, 0, 0]) insert();
    }
    for (p = ports) translate([port_c(p)[0], -wall - 1, port_c(p)[1]]) box_y(port_s(p)[0], port_s(p)[1], wall + 2);
    translate([x_xt60, -wall - 1, z_xt60]) box_y(xt60_body[0], xt60_body[1], wall + 2, 0.6);
    for (s = [-1, 1]) translate([x_xt60, -wall - 1, z_xt60 + s*xt60_holes/2]) rotate([-90, 0, 0]) cylinder(d = m25_tap, h = 8);
    for (x = [-wall - 1, in_W - 1], y = [12 : 5 : y_split - 12])   // side vents, upper half
        translate([x, y, in_H - 16]) cube([wall + 2, 2.5, 11]);
}

module grill() difference() {
    union() {
        translate([0, 0, in_H]) linear_extrude(cover_t) cover_plan(-wall, y_split - 0.3, grill_pts);
        difference() {   // locating lip inside the walls, on three sides
            translate([0.3, 0.3, in_H - 2]) cube([in_W - 0.6, y_split - 0.6, 2.01]);
            translate([1.5, 1.5, in_H - 3]) cube([in_W - 3, y_split, 4]);
            at(boss_pts) translate([0, 0, in_H - 3]) cylinder(d = boss_d + 0.6, h = 4);
        }
    }
    at(grill_pts) translate([0, 0, in_H - 1]) cylinder(d = m3, h = cover_t + 2);
    g = grill_area;
    for (x = [bx0 + g[0] + 3 : 5 : bx0 + g[1] - 3])
        translate([x - 1.25, by0 + g[2], in_H - 3]) cube([2.5, g[3] - g[2], cover_t + 4]);
}

module antcap() difference() {
    union() {
        difference() { cap_solid(); cap_hollow(); }
        translate([0, 0, in_H]) linear_extrude(cover_t) for (p = cap_pts) translate(p) circle(d = boss_d);   // screw tabs
        for (i = [0 : 2]) intersection() {   // solid around each pocket, down to the seat
            cap_solid();
            ant_frame(i) translate([0, 0, -ant_recess - sma_panel]) cylinder(d = sma_boss, h = ant_recess + sma_panel + 1);
        }
    }
    at(cap_pts) {
        translate([0, 0, in_H - 1]) cylinder(d = m3, h = cover_t + 2);
        translate([0, 0, z_cover]) cylinder(d = head_d + 1, h = cap_H);   // room for the screw head
    }
    for (i = [0 : 2]) ant_frame(i) {
        translate([0, 0, -ant_recess]) cylinder(d = ant_pocket, h = 30, $fn = 60);   // pocket, square to the antenna
        translate([0, 0, -50]) sma_hole(60);
        translate([0, 0, -ant_recess - sma_panel - 40]) cylinder(d = sma_under, h = 40);   // seat's underside
    }
}

// ---- stand-ins for the parts that go inside (assembly only)
module ghosts() {
    color("darkgreen") translate([bx0, by0, so]) cube([pcb[0], pcb[1], pcb_t]);
    color("silver") for (p = ports) translate([bx0 + p[0][0], 0.5, z_pcb + p[1][0]]) cube([p[0][1] - p[0][0], 16, p[1][1] - p[1][0]]);
    color("dimgray", 0.8) translate([bx0 + grill_area[0], by0 + grill_area[2], z_pcb]) cube([grill_area[1] - grill_area[0], grill_area[3] - grill_area[2], above]);
    color("midnightblue") translate([dcx, dcy, dc_lift]) cube(dcdc);
    color("gold") translate([x_xt60 - xt60_body[0]/2 + 0.2, -wall - 2, z_xt60 - xt60_body[1]/2 + 0.2]) cube([xt60_body[0] - 0.4, xt60_depth + wall + 2, xt60_body[1] - 0.4]);
    for (i = [0 : 2]) ant_frame(i) translate([0, 0, -ant_recess]) {
        color("goldenrod") translate([0, 0, -sma_panel - 12]) cylinder(d = 6.5, h = sma_panel + 22);   // bulkhead
        color("goldenrod") cylinder(d = 9, h = 3, $fn = 6);                                             // its nut
        color("black") translate([0, 0, 3]) cylinder(d = ant_nut, h = 8);                               // antenna's nut
        color("black") translate([0, 0, 11]) cylinder(d = 10, h = 110);
    }
}

module assembly() {
    color("dimgray") translate([0, 0, -explode]) base();
    color("steelblue") shell();
    color("lightsteelblue") translate([0, 0, explode]) grill();
    color("orange") translate([0, 0, explode]) antcap();
    if (explode == 0) ghosts();
}

if (part == "assembly") assembly();
else if (part == "base")   translate([0, 0, base_t]) base();
else if (part == "shell")  shell();
else if (part == "grill")  rotate([180, 0, 0]) translate([0, 0, -z_cover]) grill();   // top face down
else if (part == "antcap") translate([0, 0, -in_H]) antcap();                         // flat underside down

echo(str("antenna cover top ", in_H + cap_H, " mm above the base; inside ", in_W, " x ", in_D, " x ", in_H, " mm; base ", base_x1 - base_x0, " x ", base_y1 - base_y0,
         " mm; shell outside ", in_W + 2*wall, " x ", in_D + 2*wall, " x ", in_H, " mm"));
