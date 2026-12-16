class_name Sfx
extends Node
## Game sounds, synthesised at start-up (no audio files, no licences), plus
## short vibrations on phones. Preferences live on the device, not the account.

const RATE := 22050
const PREFS := "user://device.cfg"

var sound_on := true
var haptics_on := true
var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PREFS) == OK:
		sound_on = bool(cfg.get_value("feedback", "sound", true))
		haptics_on = bool(cfg.get_value("feedback", "haptics", true))
	for i in 4:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	_rng.seed = 7
	_streams = {
		"move": _wav(_knock(0.0, 0.8, 520.0)),
		"capture": _wav(_mix([_knock(0.0, 0.75, 610.0), _knock(0.045, 0.9, 430.0)])),
		"check": _wav(_chime([880.0, 1318.5], 0.42, 0.35)),
		"dice": _wav(_rattle()),
		"card": _wav(_swish()),
		"tap": _wav(_knock(0.0, 0.25, 1500.0, 0.03)),
		"win": _wav(_tune([523.25, 659.25, 783.99, 1046.5])),
		"lose": _wav(_tune([440.0, 349.23, 293.66])),
		"draw": _wav(_tune([523.25, 523.25])),
		"reward": _wav(_chime([1046.5, 1568.0], 0.3, 0.25)),
	}


func play(name: String, vibrate_ms := 0) -> void:
	if sound_on and _streams.has(name):
		var p: AudioStreamPlayer = _players[0]
		for candidate in _players:
			if not candidate.playing:
				p = candidate
				break
		p.stream = _streams[name]
		p.play()
	if haptics_on and vibrate_ms > 0 and OS.has_feature("mobile"):
		Input.vibrate_handheld(vibrate_ms)


func set_sound(on: bool) -> void:
	sound_on = on
	_save()


func set_haptics(on: bool) -> void:
	haptics_on = on
	_save()


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("feedback", "sound", sound_on)
	cfg.set_value("feedback", "haptics", haptics_on)
	cfg.save(PREFS)


# ---------------------------------------------------------------- synthesis

func _wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	return w


func _buf(seconds: float) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(int(seconds * RATE))
	return b


func _mix(parts: Array) -> PackedFloat32Array:
	var n := 0
	for p in parts:
		n = maxi(n, p.size())
	var out := PackedFloat32Array()
	out.resize(n)
	for p in parts:
		for i in p.size():
			out[i] += p[i]
	return out


## A wooden "tock": a damped low tone plus a very short noise click.
func _knock(at: float, gain: float, freq: float, length := 0.09) -> PackedFloat32Array:
	var b := _buf(at + length)
	var start := int(at * RATE)
	for i in range(start, b.size()):
		var t := (i - start) / float(RATE)
		var tone := sin(TAU * freq * t) * 0.6 + sin(TAU * freq * 2.71 * t) * 0.25
		var click := _rng.randf_range(-1.0, 1.0) * exp(-t * 500.0) * 0.6
		b[i] = gain * (tone * exp(-t * 55.0) + click)
	return b


func _chime(freqs: Array, length: float, gain: float) -> PackedFloat32Array:
	var b := _buf(length)
	for i in b.size():
		var t := i / float(RATE)
		var s := 0.0
		for f in freqs:
			s += sin(TAU * f * t)
		b[i] = gain * s / freqs.size() * minf(1.0, t * 200.0) * exp(-t * 7.0)
	return b


func _rattle() -> PackedFloat32Array:
	var parts: Array = []
	var t := 0.0
	for i in 7:
		parts.append(_knock(t, 0.45 - i * 0.04, _rng.randf_range(1700.0, 2600.0), 0.04))
		t += _rng.randf_range(0.035, 0.07)
	return _mix(parts)


func _swish() -> PackedFloat32Array:
	var b := _buf(0.13)
	var lp := 0.0
	for i in b.size():
		var t := i / float(RATE)
		lp += (_rng.randf_range(-1.0, 1.0) - lp) * 0.35
		b[i] = lp * sin(PI * t / 0.13) * 0.55
	return b


func _tune(notes: Array) -> PackedFloat32Array:
	var parts: Array = []
	for i in notes.size():
		var c := _chime([notes[i], notes[i] * 2.0], 0.45, 0.3)
		var shifted := _buf(i * 0.11)
		shifted.append_array(c)
		parts.append(shifted)
	return _mix(parts)
