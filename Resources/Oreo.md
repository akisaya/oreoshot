# OreoShot 图标

[Oreo.png](Oreo.png) 是当前使用的扁平图标原图。Oreo 的两只眼睛都弯成笑眼，白色取景框位于猫脸外侧。构建时 [Icon.swift](../Scripts/Icon.swift) 添加 macOS 图标的圆角和透明留白，并生成各尺寸的图标。[菜单栏单色模板](../Sources/OreoShot/StatusIcon.swift) 在笑眼猫头外侧绘制四个圆角，猫耳与取景框之间留有空隙。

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
