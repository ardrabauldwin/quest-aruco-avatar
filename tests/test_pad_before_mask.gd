extends "res://tests/suite.gd"
## 4 Dec 2026 (headset): "when the defibrillator arrives and I try to pick up the electrode
## pads, the breathing mask also moves with my hand". The mask took any hand closing within
## 20 cm of its spot, and the hand loop asked the mask first. Now a hand at a free pad is the
## AED's: claims_hand() is true there, the hand loop skips the mask, and touch() takes the pad.
const BVM = preload("res://scripts/mannequin/bvm_device.gd")

func run() -> Array[String]:
	failures.clear()
	var tree := Engine.get_main_loop() as SceneTree
	var patient: NaretMannequin = load("res://scenes/mannequin.tscn").instantiate()
	var model: Node3D = load("res://assets/models/aed.glb").instantiate()
	var device := NaretAED.new()
	for node in [patient, model, device]: tree.root.add_child(node)
	device.configure(model, patient)
	var mask: Node3D = BVM.new()
	patient.add_child(mask)
	mask.configure(patient)
	mask.offer()
	model.visible = true # brought by the helper, as in the app
	device._power_on()
	var pad: Node3D = device._pads.values()[0]
	pad.visible = true
	# A closed hand 5 cm above the pad's middle, with the mask's spot moved next to it.
	var hand := pad.global_position + Vector3(0.0, 0.05, 0.0)
	var palm := Transform3D(Basis.IDENTITY, hand)
	mask.global_transform = Transform3D(Basis.IDENTITY, hand + Vector3(0.10, 0.0, 0.0))
	mask._spot = patient.global_transform.affine_inverse() * mask.global_transform
	check(device.claims_hand("right", hand, hand, false, hand, true), "a closed hand at a free pad belongs to the AED")
	check(not device.claims_hand("right", hand + Vector3(0.0, 0.3, 0.0), hand + Vector3(0.0, 0.3, 0.0), false, hand + Vector3(0.0, 0.3, 0.0), true), "a hand 30 cm away does not")
	# What the hand loop does: the AED first, the mask only when the AED does not claim the hand.
	var aed_first: bool = device.claims_hand("right", hand, hand, false, hand, true) and str(mask.holder) != "right"
	if not aed_first: mask.touch("right", palm, true, false)
	check(mask.state == BVM.State.OFFERED and str(mask.holder) == "", "the mask stays on its spot")
	check(device.touch("right", hand, hand, false, hand, true), "the AED takes the hand")
	check(device._holding.get("right") == pad, "the pad is in the hand, not the mask")
	# A hand that already holds the mask keeps it, even next to a pad.
	var other := Transform3D(Basis.IDENTITY, hand + Vector3(0.0, 0.4, 0.0))
	mask.touch("left", Transform3D(Basis.IDENTITY, mask.global_position), true, false)
	check(str(mask.holder) == "left", "the mask can still be taken away from the pads")
	check(mask.touch("left", other, true, true), "the hand holding the mask keeps it")
	# Before the AED is on, a pad does not claim the hand: the mask works as before.
	var off := NaretAED.new()
	tree.root.add_child(off)
	off.configure(model, patient)
	check(not off.claims_hand("right", hand, hand, false, hand, true), "pads claim no hand while the AED is off")
	for node in [off, device, model, patient]: node.free()
	return failures
