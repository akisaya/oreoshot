# OreoShot 图标

[Oreo.png](Oreo.png) 根据 Oreo 的照片重新设计。两片黑斑在额头中间留出一道白缝，画面左侧的黑斑停在耳根，右侧的黑斑向右下方延伸，在脸颊外缘收尖。粉色只留在耳朵内侧，圆白脸上保留双笑眼和小小的 W 形微笑。

构建时 [Icon.swift](../Scripts/Icon.swift) 添加 macOS 图标的圆角和透明留白，并生成各尺寸的图标。README 使用其中 256 像素的[图标](../docs/images/oreoshot.png)。[菜单栏单色模板](../Sources/OreoShot/StatusIcon.swift) 在 20 × 18 点的画布上单独绘制，保留不对称的花纹、笑眼和外圈取景框。

## 调整右侧黑斑的提示词

使用内置 image_gen，以去掉粉色鼻子的版本为输入。

```text
Use case: precise-object-edit. Image 1 is the exact OreoShot app icon to refine. Make ONE small, very precise change on the viewer's RIGHT cheek. Remove the inward-curling end of the black fur marking. The lower end should now sweep diagonally DOWN AND RIGHT, tapering into the OUTSIDE contour of the head at the far right near the bottom of the smiling eye. Imagine a single smooth sloping boundary from the forehead down to the rightmost edge of the head. White fur below that line should continue unobstructed all the way to the right outline of the face. Erase the entire dangling black hook below the right eye level and fill that shape with plain white cheek. The tip of the black patch must touch the far RIGHT edge of the face and point outward. No inward bend at the end, no dangling curl, no comma, no return toward the mouth. Keep the upper part of the black marking, asymmetric, longer than the left one. Preserve the original external silhouette of the right cheek perfectly.

Leave the remainder of the supplied logo identical. Same narrow part in the forehead, short black marking on the viewer's left, pink inner ears, blank white muzzle with NO nose, two arched closed smile eyes, W smile, white head shape, four white viewfinder corners and full bleed violet background gradient. Match the original precise flat graphic edges, size, composition and colors. No lettering or additions. Same opaque square full-resolution artwork.
```

## 去掉粉色鼻子的提示词

使用内置 image_gen，以原始照片版图标为输入。

```text
Use case: precise-object-edit. Image 1 is the exact finished OreoShot app logo. Perform ONE tiny localized correction. Erase the salmon pink triangular nose only, located at x=50%, y=60% in the white gap between the smiling eyes and the black W shaped mouth. Seamlessly fill just that tiny triangle with the plain white of the surrounding face. The cat has NO visible nose at all. Leave the black W mouth exactly where it is with blank white space above it. No dots, marks, lines or shading in the cleared area.

Keep everything else identical to the original, including both pink ear interiors, the white face silhouette, the asymmetric black forehead and right cheek patches, both matching black closed smiling eyes, the mouth, and the exact four rounded white viewfinder corners. Preserve all original proportions, positions, contours, stroke weights, colors, and the edge-to-edge violet background gradient. Keep the original opaque square 1:1 composition at full resolution with violet extending into every corner. No other changes, no text, no extra features.
```

## Oreo 照片版提示词

使用内置 image_gen。第一张参考图是 Oreo 的正面照片，第二张是[原双笑眼版](https://github.com/akisaya/oreoshot/blob/v1.3.18/Resources/Oreo.png)。原始照片未收录到仓库。

```text
Use case: logo-brand. Create the final square, full-bleed master artwork for OreoShot, a native macOS screenshot app. One iconic graphic. Image 1 is the actual cat Oreo, the essential reference for head shape and markings. Image 2 is our existing icon for visual language, expression, brand violet and the placement of the four white screenshot corners. Redesign the mascot based on Image 1.

Draw a front-facing, unmistakably Oreo cat HEAD ONLY as a refined, extremely simple vector-style mascot. Capture this particular cat’s broad, gently squashed dumpling face, plump white jowls, and two slightly splayed, upright softly pointed ears. Use big smooth shapes and precise, friendly curves. Distill the actual markings into TWO ink-charcoal shapes, separated at top center by a thin white parting which opens into a broad white inverted V down the forehead. On the viewer's LEFT, a SHORT dark cap at the base of the ear reaches toward the middle of the forehead, ends high, leaving the whole cheek PURE WHITE. On the viewer's RIGHT, a longer dark cap sweeps from the forehead along the ear base and hooks softly down the OUTER EDGE of that cheek to just BELOW the eye, like a little curved comma at the outer temple. This ASYMMETRY is key. Leave both eyes completely on clear white fur, never inside the dark patch. A hint of petal pink nested inside each ear, a tiny rounded triangular rose-pink nose and a simple short dark W smile directly underneath. Two joyful matching thick black closed smiling eyes, rounded upward arches ∩ ∩ as in Image 2. Wide-set, quiet, cute and confident. Keep it sparse and beautifully balanced.

Centered head about 61 percent of canvas width. Frame the entire floating cat with exactly four perfectly matched white, rounded L strokes, with rounded ends and elbows, in the four outer corners, as in Image 2, with generous violet negative space separating them from the ears and face. The mark should read instantly at 32px. Background from luminous periwinkle violet at top to rich saturated blue-violet at bottom, a very subtle smooth transition. Clean hard-edged logo shapes, mostly flat inks, no outer stroke. Full bleed opaque 1:1 square at maximum resolution. Violet fills all four sharp canvas corners. The app will mask the corners itself. No outer tile, margins, borders, drop shadows, 3D, fur, texture, sketchiness, whiskers, cheek blush, sparkle, props, typography, lettering, or mockup.
```

## 双笑眼版提示词

使用内置 image_gen，以[单眼眨眼版](Oreo-Wink.png)为输入。

```text
Use case: precise-object-edit. Image 1 is the finished OreoShot app logo, edit this exact asset. Make ONE tiny local edit to the eye on the viewer's LEFT. Replace the solid round black dot with an exact mirrored copy of the smiling eye on the viewer's right. The two eyes must both be identical upward arches ∩ ∩, giving the cat a cheerful closed-eye smile. Same black stroke weight, same rounded ends, identical width, height and curvature, perfectly level, balanced symmetrically about the center of the face. Leave the right eye unchanged. No open eyes, no dots, no pupils or extra facial features.

Keep everything else exactly as in the supplied image, including the little w-shaped mouth, cat silhouette, relative size and position, ears, black forehead spot, and all FOUR white viewfinder brackets in their current positions around the outside of the whole head. Preserve the flat solid violet full-bleed square background, original colors, shape and framing. No text, no border, no extra detail. Return the same 1:1 square logo image.
```

## 外圈取景框版提示词

使用内置 image_gen，以[左眼取景框版](Oreo-Eye.png)为输入。

```text
Use case: precise-object-edit, logo. Image 1 is the existing square OreoShot app icon. Do a very faithful minimal graphic edit.

Move the four viewfinder corner brackets from the cat's left eye onto the violet background OUTSIDE the entire cat silhouette, so the whole cat head is in focus.
1. Completely erase the little purple viewfinder from the left eye. The left eye is now simply the original single solid black round dot on clean uninterrupted white fur. No other marks around either eye.
2. Keep the EXACT same white cat face, rounded ear shapes, asymmetric black forehead spot, wink on the right, and black w-shaped smile. Uniformly scale the whole cat head down just enough so it is centered and fills about 62% of the square canvas width. Do not change facial proportions or expression.
3. On the purple negative space outside the head, add exactly four matching WHITE viewfinder corners. These are four separate short, softly rounded L-shaped strokes framing the entire cat in a large implied square, one per outer corner, like the macOS viewfinder symbol. Precise fourfold symmetry. Each stroke has round caps, thickness about 4 percent of the image width, each arm about 14 percent of the image width and a nicely rounded elbow. Inset the strokes well from the edges of the image, about ten percent safe margin on all four sides. Make the brackets secondary to the face, nicely spaced, with a clear strip of purple air between the brackets and the ears. No contact with the cat, no long lines and no connected border.

Preserve the original saturated solid blue-violet full-bleed background filling all four square corners. Same flat vector style, clean simple curves, exactly three inks. No new embellishments, no outline around the face, no nose, whiskers or extra features, no stars, no other frames, no shades, no gradients, no lettering, no rounded icon tile, no padding outside the solid purple area. Output just the square edge-to-edge image, ready to be masked by macOS.
```

## 左眼取景框版提示词

使用内置 image_gen，以[前一版图标](Oreo-3D.png)为输入。

```text
Use case: logo-brand. Image 1 is the old app icon to redesign. Radically simplify it into an extremely minimal FLAT logo, a single bold graphic symbol like a classic Japanese graphic designer's logo for a beloved Mac utility. It should have the clarity and simplicity of a pictogram at 32 px. Keep only Oreo's white cat identity, one small black forehead spot, and the violet brand color. Throw out every 3D element, the camera, lens, paw, and body.

ONE centered symbol on a perfectly solid vivid blue-violet background (#6054ED), filling the square image all the way to its four sharp corners. The design is one clean white cat-head silhouette seen straight on, with gently rounded triangular ears, smooth broad squishy cheeks, beautifully proportioned geometric curves. No outline. Show the COMPLETE floating white cat head with comfortable violet space around all sides, about 74 percent of the canvas width. It is a logo, not a portrait. The ears are entirely solid white. One small asymmetric soft charcoal-black cow spot grows from the top edge of the forehead just right of center between the ears. Very simple friendly face: on the viewer's left a small solid black round dot eye framed by FOUR very short, chunky, round-ended violet corner brackets like a tiny screenshot focus symbol around this eye only. NO actual camera or lens. The right eye is a single thick curved black wink. A tiny centered, soft w-shaped cat smile. Bold chunky forms, precise curves, generous breathing room, charming and instantly memorable.

Use exactly three completely flat inks: vivid blue-violet, pure white, near-black. Crisp vector-like color fields. Absolutely no shading, no gradients, no shadows, no texture, no 3D, no glow, no reflections, no highlights, no pink, no inner ears, no cheek stripes, no whiskers, no nose, no extra motifs, no stars, no text, no lettering. Full bleed square 1:1. No outer frame, no rounded icon tile, no mockup, no presentation sheet.
```

## 前一版立体图标提示词

```text
Use case: logo-brand
Asset type: final square full-bleed artwork for a macOS screenshot app icon named OreoShot. One icon, head-on, 1:1, edge-to-edge image. The system mask will be applied separately.

Design a striking, extremely legible, premium 3D app icon. The entire composition is a close portrait of Oreo, a lovable mostly WHITE black-and-white bicolor cat, holding one thick round photographic camera lens up to one eye as if taking a snapshot. Make the cat iconic with a slightly tilted head, a broad soft rounded white face, two distinct upright triangular white ears with soft coral-pink insides, a tiny pink triangular nose, a small smiling cat mouth, and ONE round expressive shiny dark eye looking straight out. The other eye is playfully hidden behind the lens. Oreo is over 90 percent pure snow white. The only black fur is one distinctive small asymmetrical ink-black cow spot on the upper forehead between the ears, and another small black patch on the visible outer shoulder on the viewer's right. Keep a generous white space around these spots. Both ears white, cheeks white, both paws white. No eye patches, no stripes, no dark cap or mask.

On the viewer's left, Oreo's one pudgy white front paw curls around the lower edge of a single gorgeous black camera lens held over the cat's eye. Lens faces precisely forward, diameter about 35 percent of image width, clean chunky graphite rim and deep luminous sapphire-indigo optical glass with a sweeping cyan and violet reflection and a crisp white glint. It's unmistakably a camera lens. The lens and the other eye are the focal points. Keep the small face readable. A little of the white upper body and the shoulder spot show at the bottom edge.

Art direction: sculpted minimal designer vinyl figurine, beautifully polished soft matte white ceramic forms, very tasteful dimensional studio lighting from above left, gentle lavender ambient occlusion, strong large silhouettes and graphic simplicity even at 32 px. Soft color gradients. Confident, charming and clever, restrained detail. No realistic fur strands. Background is a seamless saturated periwinkle to rich blue-violet gradient, lighter at top, deep violet at bottom, completely filled to all four edges and corners. Cat fills about 84% of width with air at sides and 9% clear space above ear tips. Show both ears in full. Crop chest at bottom canvas edge.

Crucial: ONLY the square full-bleed art, NO icon plate, no rounded corners, no border, no white margins, no UI, no text or writing, no numbers, no logos, no other objects, no extra eyes, no extra paws, no collar, no camera body, no eyewear, no decorative stars.
```
