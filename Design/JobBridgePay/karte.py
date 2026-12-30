"""Blender 4.4. Run from the repository root with --background --threads 1 --python this_file -- output_dir width samples."""
import bpy, json, math, sys
from pathlib import Path
from mathutils import Matrix, Vector

out, width, samples = sys.argv[sys.argv.index('--') + 1:][:3]
out = Path(out).resolve()
out.mkdir(exist_ok=True, parents=True)
here = Path(__file__).parent
fonts = here.parents[1] / 'app-ios/Fonts'
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'
sc.cycles.device = 'CPU'
sc.cycles.samples = int(samples)
sc.cycles.max_bounces = 3
sc.cycles.diffuse_bounces = 1
sc.cycles.use_denoising = True
sc.cycles.denoiser = 'OPENIMAGEDENOISE'
sc.render.resolution_x = int(width)
sc.render.resolution_y = round(int(width)*9/16)
sc.render.resolution_percentage = 100
sc.render.image_settings.file_format = 'PNG'
sc.render.image_settings.color_mode = 'RGB'
sc.render.filepath = str(out/'Pay.png')
sc.view_settings.view_transform = 'AgX'
sc.view_settings.look = 'AgX - Medium High Contrast'
sc.world = bpy.data.worlds.new('Studio')
sc.world.use_nodes = True
sc.world.node_tree.nodes['Background'].inputs[0].default_value = (.46,.51,.56,1)
sc.world.node_tree.nodes['Background'].inputs[1].default_value = .35

def obj(name, data, pos=(0,0,0)):
    ob = bpy.data.objects.new(name, data)
    sc.collection.objects.link(ob)
    ob.location = pos
    return ob

def tint(m, base, metal, rough):
    m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = (*base,1)
    b.inputs['Metallic'].default_value = metal
    b.inputs['Roughness'].default_value = rough
    return b

def alloy(name, color, metal, rough, grain=0):
    m = bpy.data.materials.new(name)
    b = tint(m, color, metal, rough)
    if grain:
        n = m.node_tree.nodes.new
        link = m.node_tree.links.new
        uv = n('ShaderNodeTexCoord')
        noise = n('ShaderNodeTexNoise')
        noise.inputs['Scale'].default_value = grain
        noise.inputs['Detail'].default_value = 2
        noise.inputs['Roughness'].default_value = .68
        link(uv.outputs['Object'],noise.inputs['Vector'])
        if metal < .8:
            gr = n('ShaderNodeValToRGB')
            for i,level in enumerate([.33,.68]):
                stop=gr.color_ramp.elements[i]
                stop.position=level
                stop.color=(.004,.008,.013,1) if i==0 else (.058,.076,.094,1)
            link(noise.outputs['Fac'],gr.inputs['Fac'])
            link(gr.outputs['Color'],b.inputs['Base Color'])
        bump = n('ShaderNodeBump')
        bump.inputs['Strength'].default_value = .3 if metal < .8 else .07
        bump.inputs['Distance'].default_value = .0024
        link(noise.outputs['Fac'],bump.inputs['Height'])
        link(bump.outputs['Normal'],b.inputs['Normal'])
    return m

body = alloy('Graphit • Feinkorn',(.012,.017,.024),.64,.29,67)
core = alloy('Titankern',(.10,.145,.22),.78,.245)
edge = alloy('Polierte Fase',(.50,.68,.94),.90,.09)
silver = alloy('Weißgold',(.83,.895,.97),.88,.21,160)
chrome = alloy('Chrom',(.82,.895,.99),.99,.117)
satin = alloy('Platin',(.54,.56,.58),.98,.138,132)
letter = alloy('Silberdruck',(.69,.78,.91),.54,.29)
foil = alloy('Prismenfolie',(.53,.71,1),.98,.11)
b = foil.node_tree.nodes['Principled BSDF']
ramp = foil.node_tree.nodes.new('ShaderNodeValToRGB')
noise = foil.node_tree.nodes.new('ShaderNodeTexNoise')
noise.inputs['Scale'].default_value = 3.2
noise.inputs['Detail'].default_value = .48
for t,rgb in [(.2,(.2,.39,1)),(.37,(.08,1,.97)),(.47,(.15,.38,1)),(.53,(.94,.29,.88)),(.62,(.98,.77,.25)),(.69,(.1,.95,1)),(.8,(.63,.88,1))]:
    ramp.color_ramp.elements.new(t).color=(*rgb,1)
foil.node_tree.links.new(noise.outputs['Fac'],ramp.inputs['Fac'])
foil.node_tree.links.new(ramp.outputs['Color'],b.inputs['Base Color'])
foil.node_tree.links.new(ramp.outputs['Color'],b.inputs['Emission Color'])
b.inputs['Emission Strength'].default_value=.98

def slab(name, points, z0,z1, mat,bevel,side=None):
    n=len(points)
    pts=[(x,y,z) for z in (z0,z1) for x,y in points]
    faces=[tuple(range(n-1,-1,-1)),tuple(range(n,2*n))]
    faces.extend((i,(i+1)%n,n+(i+1)%n,n+i) for i in range(n))
    mesh=bpy.data.meshes.new(name)
    mesh.from_pydata(pts,[],faces)
    mesh.update()
    shape=obj(name,mesh)
    mesh.materials.append(mat)
    if side: mesh.materials.append(side)
    for face in mesh.polygons[2:]:
        face.use_smooth=True
        face.material_index=1 if side else 0
    if bevel:
        mod=shape.modifiers.new('Fase','BEVEL')
        mod.width=bevel
        mod.segments=5
        mod.harden_normals=True
        mod.limit_method='ANGLE'
        mod.angle_limit=.18
        if side: mod.material=1
        normal=shape.modifiers.new('Flächennormalen','WEIGHTED_NORMAL')
        normal.keep_sharp=True
    return shape

def outline(inset):
    r=.47
    return [(x+(r-inset)*math.cos(a),y+(r-inset)*math.sin(a))
            for i,(x,y) in enumerate([(8.56-r,5.398-r),(r,5.398-r),(r,r),(8.56-r,r)])
            for j in range(41) for a in [(i+j/40)*math.pi/2]]

slab('Kern',outline(.003),-.134,-.031,core,.013)
slab('Lichtkante',outline(.001),-.084,-.039,edge,.008)
slab('Karte',outline(0),-.039,.0,body,.014)
slab('Grund', [(-45,-45),(45,-45),(45,45),(-45,45)],-2.10,-2.05,
     alloy('Nachtblau',(.033,.048,.067),.09,.57),0)

def path(name, loops, pos, mat, thickness,bevel):
    c=bpy.data.curves.new(name,'CURVE')
    c.dimensions='2D'
    c.fill_mode='BOTH'
    c.extrude=thickness
    c.bevel_depth=bevel
    c.bevel_resolution=4
    for loop in loops:
        p=c.splines.new('POLY')
        p.points.add(len(loop)-1)
        for q,(x,y) in zip(p.points,loop): q.co=x,y,0,1
        p.use_cyclic_u=True
    c.materials.append(mat)
    return obj(name,c,pos)

# Outlines in bridge.json come from the alpha contour of JobBridgeLogo.png.
contours=json.loads((here/'bridge.json').read_text())
bridge=[[(1.58*(x-309)/609,1.58*(186-y)/609) for x,y in trace] for trace in contours]
path('Brücke • Kante',bridge,(1.98,1.94,.015),chrome,.011,.009)
path('Brücke • Prägung',bridge,(1.98,1.94,.028),silver,.005,.004)

def wordmark(text, x,y, size, weight,mat):
    curve=bpy.data.curves.new(text, 'FONT')
    curve.body=text
    curve.font=bpy.data.fonts.load(str(fonts/('Geist-'+weight+'.otf')))
    curve.align_x='CENTER'
    curve.align_y='CENTER'
    curve.space_character=.98
    curve.extrude=.004
    curve.bevel_depth=.0018
    curve.bevel_resolution=3
    curve.materials.append(mat)
    ob=obj(text,curve,(x,y,.008))
    bpy.context.view_layer.update()
    ob.scale.x=ob.scale.y=size/ob.dimensions.x

wordmark('JobBridge',1.98,1.11,1.98,'SemiBold',letter)

# Three inlaid regions share the geometry of the two circular stamp dies.
rad=.779
offset=.483
cx,cy=6.81,1.88
a=math.acos(offset/rad)
def arc(center,start,end,amount=96):
    return [(cx+center+rad*math.cos(v),cy+rad*math.sin(v)) for i in range(amount)
            for v in [start+(end-start)*i/amount]]
left=arc(-offset,a,2*math.pi-a)+arc(offset,math.pi+a,math.pi-a)
middle=arc(-offset,-a,a)+arc(offset,math.pi-a,math.pi+a)
right=arc(offset,math.pi+a,3*math.pi-a)+arc(-offset,a,-a)
for i,(pts,metal) in enumerate([(left,chrome),(middle,satin),(right,chrome)]):
    pts=[(x+(i-1)*.021,y) for x,y in pts]
    slab('Folie '+str(i+1),pts,.002,.023,foil,.007)
    slab('Prägung '+str(i+1),pts,.020,.041,metal,.008,foil)
wordmark('mastercard',cx,.802,2.14,'Medium',letter)

# Orthographic macro lens. Frame the near corner, leaving the far edge outside the shot.
x=Vector((1,-.201,-.82)).normalized()
y=Vector((-.288,1,-.489/.82)).normalized()
matrix=Matrix([x,y,x.cross(y)])
normal=matrix.col[2]
cam=obj('Makro',bpy.data.cameras.new('Makro'))
cam.data.type='ORTHO'
cam.data.ortho_scale=8.13
cam.rotation_euler=matrix.to_euler()
cam.location=Vector((4.39,1.65,0))+normal*17
sc.camera=cam
if '--full' in sys.argv:
    # A wider lens for the sheet, keeping the card in the same studio.
    matrix = Matrix.Rotation(.109,3,'Z') @ Matrix.Rotation(.46,3,'X') @ Matrix.Rotation(-.33,3,'Y')
    cam.rotation_euler=matrix.to_euler()
    normal=matrix.col[2]
    cam.location=Vector((4.28,2.699,0))+normal*17
    cam.data.ortho_scale=11.6
    wordmark('Pay',7.54,4.59,.9,'Medium',letter)
    def plate(x,y,w,h,r,z,material):
        coords=[(x+u*(w/2-r)+r*math.cos(t),y+v*(h/2-r)+r*math.sin(t))
                for i,(u,v) in enumerate([(1,1),(-1,1),(-1,-1),(1,-1)])
                for j in range(13) for t in [(i+j/12)*math.pi/2]]
        slab('Chip',coords,z,z+.012,material,.004)
    plate(1.32,4.0,1.31,1.044,.19,0,core)
    for k in (-1,1):
        for j in range(3):
            plate(1.32+.426*k,4.+(j-1)*.321,.384,.303,.063,.01,satin)
    plate(1.32,4.0,.428,.94,.13,.01,chrome)
    plate(1.32,4.0,.316,.48,.12,.02,satin)

def box(name, pos, target, power, color, w,h,tilt=0):
    data=bpy.data.lights.new(name,'AREA')
    data.shape='RECTANGLE'
    data.color=color
    data.energy=power
    data.size=w
    data.size_y=h
    light=obj(name,data,pos)
    quat=(Vector(target)-light.location).to_track_quat('-Z','Y')
    light.rotation_euler=(quat.to_matrix() @ Matrix.Rotation(tilt,3,'Z')).to_euler()
    return light

refl=Vector((-normal.x,-normal.y,normal.z))
def strip(name,x,y,power,color,w,h,tilt=0):
    pt=Vector((x,y,0))
    return box(name,pt+refl*7.2,pt,power,color,w,h,tilt)
strip('Softbox',5.69,1.68,99,(.96,.98,1),1.03,9,.78)
strip('Lichtband',1.52,1.84,29,(.67,.82,1),.45,6,.83)
strip('Rand',8.9,.53,18,(.69,.84,1),.36,8,.95)
box('Fülllicht',(-4.3,-1.7,5.8),(1.6,2.,0),152,(.66,.80,1),4.3,6.0)
box('Reflex',(-.72,-.65,.05),(.1,.2,-.01),19,(.23,.54,1),.84,.22)
box('Kantenlicht',(7,-5,2.7),(6,2,0),48,(.95,.98,1),.33,8)
if '--full' not in sys.argv:
    box('Seitenlicht',(10,3,.4),(6,2,0),24,(.29,.49,1),.18,5)

def halo(mat,location,hues):
    nodes=mat.node_tree.nodes
    link=mat.node_tree.links.new
    d=nodes.new('ShaderNodeVectorMath')
    d.operation='DISTANCE'
    d.inputs[1].default_value=location
    link(nodes.new('ShaderNodeNewGeometry').outputs['Position'],d.inputs[0])
    mul=nodes.new('ShaderNodeMath')
    mul.operation='DIVIDE'
    mul.inputs[1].default_value=hues[-1][0]
    link(d.outputs['Value'],mul.inputs[0])
    palette=nodes.new('ShaderNodeValToRGB')
    ramp=palette.color_ramp
    ramp.elements.remove(ramp.elements[1])
    for i,(reach,color) in enumerate(hues):
        elem=ramp.elements.new(reach/hues[-1][0]) if i else ramp.elements[0]
        elem.color=(*color,1)
    link(mul.outputs['Value'],palette.inputs['Fac'])
    p=nodes['Principled BSDF']
    link(palette.outputs['Color'],p.inputs['Emission Color'])
    p.inputs['Emission Strength'].default_value=1
halo(edge,(.13,.13,-.062),[(0,(120,200,270)),(.038,(16,32,76)),(.062,(.5,1.5,3)),(.12,(.08,.14,.26)),(.66,(.018,.032,.06)),(5.5,(.01,.016,.027))])
halo(bpy.data.materials['Nachtblau'],(2.16,1.78,-2.05),[(0,(.071,.13,.229)),(.28,(.052,.085,.135)),(2.1,(.035,.051,.081)),(6,(.003,.005,.009))])
sc.use_nodes=True
tree=sc.node_tree
tree.nodes.clear()
r=tree.nodes.new('CompositorNodeRLayers')
g=tree.nodes.new('CompositorNodeGlare')
g.glare_type='FOG_GLOW'
g.quality='HIGH'
g.threshold=4.8
g.size=8 if int(width) >= 1600 else 7
tree.links.new(r.outputs['Image'],g.inputs['Image'])
tree.links.new(g.outputs['Image'],tree.nodes.new('CompositorNodeComposite').inputs['Image'])
if '--save' in sys.argv:
    bpy.ops.file.pack_all()
    bpy.ops.wm.save_as_mainfile(filepath=str(out/'JobBridge-Pay.blend'), compress=True)
bpy.ops.render.render(write_still=True)
