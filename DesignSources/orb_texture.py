# Renders the petal texture inside the glass orb (Thoughts/Assets.xcassets/OrbTexture).
# Run: /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -P DesignSources/orb_texture.py -- out.png 7 1024 96
# Then convert to grayscale, auto-contrast, and blur slightly (about 2px) before adding it as orb-texture.png.
import bpy, math, sys
args = sys.argv[sys.argv.index("--")+1:]
out = args[0]; seed = int(args[1]) if len(args) > 1 else 3; res = int(args[2]) if len(args) > 2 else 512; samples = int(args[3]) if len(args) > 3 else 48

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
prefs = bpy.context.preferences.addons['cycles'].preferences
try:
    prefs.compute_device_type = 'METAL'; prefs.get_devices()
    for d in prefs.devices: d.use = True
    scene.cycles.device = 'GPU'
except Exception as e: print("cpu", e)
scene.cycles.samples = samples
scene.cycles.use_denoising = True
scene.render.resolution_x = scene.render.resolution_y = res
scene.render.film_transparent = False
scene.view_settings.view_transform = 'AgX'
scene.view_settings.look = 'AgX - Very High Contrast'

# A sheet of thin, deeply folded petals: a dense plane pushed around by layered noise.
bpy.ops.mesh.primitive_grid_add(x_subdivisions=900, y_subdivisions=900, size=3)
sheet = bpy.context.object
bpy.ops.object.shade_smooth()

mat = bpy.data.materials.new("petal"); mat.use_nodes = True
bsdf = mat.node_tree.nodes["Principled BSDF"]
bsdf.inputs["Base Color"].default_value = (0.92, 0.9, 0.88, 1)
bsdf.inputs["Roughness"].default_value = 0.42
bsdf.inputs["Subsurface Weight"].default_value = 0.3
bsdf.inputs["Subsurface Radius"].default_value = (0.35, 0.3, 0.3)
bsdf.inputs["Subsurface Scale"].default_value = 0.25
bsdf.inputs["Sheen Weight"].default_value = 0.35
# Flowing ruffles: warped bands for the folds, slow noise for the swell, true displacement so light wraps them.
nt = mat.node_tree; N = nt.nodes; L = nt.links
coord = N.new("ShaderNodeTexCoord")
warp = N.new("ShaderNodeTexNoise"); warp.inputs["Scale"].default_value = 0.9; warp.inputs["Detail"].default_value = 2.0
warp.noise_dimensions = '4D'; warp.inputs["W"].default_value = seed
mixv = N.new("ShaderNodeMix"); mixv.data_type = 'VECTOR'; mixv.inputs["Factor"].default_value = 0.75
L.new(coord.outputs["Object"], mixv.inputs[4]); L.new(warp.outputs["Color"], mixv.inputs[5])
wave = N.new("ShaderNodeTexWave"); wave.wave_type = 'BANDS'; wave.bands_direction = 'DIAGONAL'
wave.inputs["Scale"].default_value = 3.4; wave.inputs["Distortion"].default_value = 9.0
wave.inputs["Detail"].default_value = 3.0; wave.inputs["Detail Roughness"].default_value = 0.45
L.new(mixv.outputs[1], wave.inputs["Vector"])
swell = N.new("ShaderNodeTexNoise"); swell.inputs["Scale"].default_value = 0.35; swell.noise_dimensions = '4D'
swell.inputs["W"].default_value = seed * 1.7
L.new(coord.outputs["Object"], swell.inputs["Vector"])
add = N.new("ShaderNodeMath"); add.operation = 'MULTIPLY_ADD'; add.inputs[1].default_value = 0.55
L.new(wave.outputs["Fac"], add.inputs[0]); L.new(swell.outputs["Fac"], add.inputs[2])
disp = N.new("ShaderNodeDisplacement"); disp.inputs["Scale"].default_value = 0.42; disp.inputs["Midlevel"].default_value = 0.5
L.new(add.outputs[0], disp.inputs["Height"])
L.new(disp.outputs[0], N["Material Output"].inputs["Displacement"])
mat.displacement_method = 'DISPLACEMENT'
sheet.data.materials.append(mat)

# Light from above left, a cool fill from below right, and a dark room so folds keep their depth.
def area(name, loc, rot, size, energy, color=(1,1,1)):
    l = bpy.data.lights.new(name, 'AREA'); l.size = size; l.energy = energy; l.color = color
    o = bpy.data.objects.new(name, l); o.location = loc; o.rotation_euler = rot
    scene.collection.objects.link(o)
area("key", (-3.2, -1.2, 1.6), (math.radians(68), 0, math.radians(-70)), 1.2, 700)
area("fill", (3.5, 3, 2), (math.radians(-55), 0, math.radians(130)), 3, 35, (0.85, 0.9, 1))
area("rim", (0, 4, 1.2), (math.radians(-75), 0, math.radians(180)), 2, 260)
world = bpy.data.worlds.new("w"); scene.world = world; world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.02, 0.02, 0.025, 1)

cam = bpy.data.cameras.new("cam"); cam.lens = 42
c = bpy.data.objects.new("cam", cam); scene.collection.objects.link(c); scene.camera = c
c.location = (0.0, -0.35, 1.75); c.rotation_euler = (math.radians(12), 0, math.radians(seed * 9))
scene.render.filepath = out
bpy.ops.render.render(write_still=True)
