// Parametric box
// Outer width in mm
width = 40; // [10:1:200]
/* [Lid] */
with_lid = true;
label = "BOX"; // [BOX, LID, NONE]

$fn = 64;

module box(w, h = 20) {
  difference() {
    cube([w, w, h], center = true);
    translate([0, 0, 2]) cube([w - 4, w - 4, h], center = true);
  }
}

box(width);
