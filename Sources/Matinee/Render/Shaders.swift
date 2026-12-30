/// The drawing programs that run on the graphics chip. The glass is the one Kea uses. All positions run from the top left.
enum Shaders {
    static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct Full { float4 at [[position]]; };
    vertex Full full(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2 - 1, 0, 1) }; }

    constexpr sampler S(filter::linear, mip_filter::linear, address::clamp_to_edge);

    static float h1(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    static float n2(float2 p) { float2 i = floor(p), f = fract(p); f = f * f * f * (f * (f * 6 - 15) + 10); return mix(mix(h1(i), h1(i + float2(1, 0)), f.x), mix(h1(i + float2(0, 1)), h1(i + 1), f.x), f.y); }
    static float fbm(float2 p) { float a = .5, s = 0; for (int i = 0; i < 6; i++) { s += a * n2(p); p = float2x2(float2(1.6, 1.2), float2(-1.2, 1.6)) * p + 3.1; a *= .5; } return s; }
    static float edge(float2 p, float2 h, float r) { float2 q = abs(p) - h + r; return length(max(q, 0)) + min(max(q.x, q.y), 0.) - r; }
    static float4 over(float4 a, float4 b) { return a + b * (1 - a.a); }

    // MARK: The curtain behind the window

    /// The colour of the cloth at a place. x runs from -k/2 to k/2, y from 0 at the top to 1.
    static float3 cloth(float x, float y, float breath, float2 fc) {
        float sway = (fbm(float2(x * 1.5 + breath * .02, .7 + y * .22)) - .5) * 1.1 + .035 * sin(y * 3 + x * 4 + breath * .5), q = (x + sway * .10) * 27;
        float s1 = sin(q), s2 = sin(q * .47 + 1.3), s3 = sin(q * 2.6 + sway * 9 + y * 1.2);
        float h = s1 * .62 + s2 * .30 + s3 * .10, sl = cos(q) * .62 + cos(q * .47 + 1.3) * .16 + cos(q * 2.6 + sway * 9 + y * 1.2) * .20;
        float df = clamp(.54 + .56 * sl, 0., 1.), oc = smoothstep(-.95, .5, h), lamp = exp(-(x * x * .42 + (y - .12) * (y - .12) * .85));
        float3 c = mix(float3(.17, .006, .024), float3(.72, .036, .062), df * (.35 + .65 * oc));
        c += float3(1, .27, .20) * pow(df, 4.) * oc * .26;
        c += float3(1, .50, .40) * pow(clamp(1 - abs(sl - .72) * 2.2, 0., 1.), 3.) * .12 * oc;
        c *= .16 + 1.08 * lamp;
        c *= 1 + .07 * (n2(fc * float2(1.1, .16)) - .5) + .05 * (h1(fc) - .5);
        return clamp(c + (h1(fc + .37) - .5) / 255, 0., 1.);
    }

    /// The curtain in front of a film. rect: where. a: corner, how far it is open 0…1, time, alpha.
    struct Drape { float4 rect, a; };
    fragment float4 curtain(Full in [[stage_in]], constant Drape &U [[buffer(0)]]) {
        float2 hf = U.rect.zw * .5, p = in.at.xy - U.rect.xy, u = p / U.rect.zw; float on = clamp(.5 - edge(p - hf, hf, U.a.x), 0., 1.) * U.a.w; if (on <= 0) return float4(0);
        float open = U.a.y, side = min(u.x, 1 - u.x), lift = open * (1 - open) * 4, w = .5 * (1 - open) + open * -.03;
        float hem = w + lift * (.035 * (u.y - .5) + .012 * sin(u.y * 5 + U.a.z * 5)), px = 1 / U.rect.z;
        float cover = smoothstep(hem + px, hem - px, side), shade = (1 - cover) * .55 * exp(-max(0., side - hem) * 26) * smoothstep(0., .04, open) * (1 - open);
        /* the folds are pushed together as the cloth is drawn aside */
        float s = side / max(w, .04) * .5, x = (u.x < .5 ? s : 1 - s) - .5; float3 c = cloth(x * U.rect.z / U.rect.w, u.y, U.a.z, in.at.xy) * mix(1., .72, smoothstep(hem - .05, hem, side) * step(.001, open));
        float a = max(cover, shade); return float4(c * cover, a) * on;
    }

    // MARK: The page with the glass, its ring, its wave and the light that reads

    /// size: page width and height, pixels for one point, whether nothing lies outside the page.
    struct Glass { float4 size, box, wave, a, b, pool, more; };

    static float2 outward(float2 p, float2 h, float r) {
        float2 e = float2(.5, 0), g = float2(edge(p + e.xy, h, r) - edge(p - e.xy, h, r), edge(p + e.yx, h, r) - edge(p - e.yx, h, r)); float l = length(g); return l > .0001 ? g / l : float2(0);
    }

    fragment float4 glass(Full in [[stage_in]], constant Glass &U [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
        float2 P = U.size.xy; float sc = U.size.z, solid = U.size.w; float2 here = in.at.xy / sc;
        auto pg = [&](float2 p) { float4 c = t.sample(S, p / P, level(0)); return solid > .5 ? float4(c.rgb, 1) : c; };
        auto known = [&](float2 p) { float2 k = step(float2(0), p) * step(p, P); return k.x * k.y; };
        float4 O = pg(here); float w = U.wave.z;
        if (w < 1) {
            float e = 1 - pow(1 - w, 2.2), rc = 20 + e * 330, bd = 16 + e * 30, lf = 1 - w; float2 v = here - U.wave.xy; float d = length(v), u = (rc - d) / bd;
            if (u > 0 && u < 1 && d > .5) {
                float hill = sin(u * 3.14159), sl = cos(u * 3.14159); float2 dr = v / d, fr = here - dr * sl * 8 * lf; float k = hill * min(1., lf * 1.6) * known(fr);
                float4 c = pg(fr); c.rgb += (.12 * hill * lf * (sl > 0 ? 1 : -.5)) * c.a; O = mix(O, clamp(c, 0., 1.), k);
            }
        }
        if (U.pool.w > .01) { float f = exp(-pow(length(here - U.pool.xy) / U.pool.z, 2.)); O.rgb *= mix(float3(1), mix(float3(.34, .33, .46), float3(1.10, 1.04, .96), f), U.pool.w); O.rgb += float3(1, .66, .30) * f * f * .30 * U.pool.w * O.a; }
        if (U.more.x > .01) { float f = edge(here - U.box.xy, max(U.box.zw, float2(1)), U.a.x); O.rgb *= 1 - .42 * U.more.x * smoothstep(0., 26., f); }
        float str = U.a.y;
        if (str > .01) {
            float2 m = U.box.xy, h = max(U.box.zw, float2(1)); float r = min(U.a.x, min(h.x, h.y)); float2 p = here - m; float d = edge(p, h, r);
            float bl = 9 + U.a.z * .45, s = edge(p - float2(0, 3 + U.a.z * .28), h, r);
            O = over(float4(0, 0, 0, .26 * (1 - smoothstep(-bl, bl, s)) * smoothstep(-1., 1., d) * str), O);
            float in_ = clamp(.5 - d * sc, 0., 1.);
            if (in_ > 0) {
                float2 n = outward(p, h, r); float room = min(1., h.y / 32), rim = min(U.a.w, min(h.x, h.y) * .6), k = clamp(1 + d / rim, 0., 1.);
                float grow = 1 + clamp(15 / (h.x * 2), .012, .2) * (1 - k * k);
                float2 g = m + p / grow + n * (U.a.w * 1.55 * room * k * k); float sp = 1.1 * k * k * U.a.w / 11;
                float4 cr = pg(g + n * sp), cg = pg(g), cb = pg(g - n * sp), c = float4(cr.r, cg.g, cb.b, max(cg.a, max(cr.a, cb.a))) * known(g);
                float f = dot(n, normalize(float2(-.55, -.83))), ln = 1 - smoothstep(0., 1.5, abs(d + .9));
                float sh = ln * (.30 + .62 * pow(clamp(f, 0., 1.), 1.6) + .34 * pow(clamp(-f, 0., 1.), 2.));
                float sn = .07 * clamp(1 - (p.y + h.y) / (h.y * 1.3), 0., 1.) + .10 * k * k * clamp(f, 0., 1.);
                c.rgb *= 1 - .10 * k * k * clamp(-f, 0., 1.); c = over(float4(sn), c);
                if (U.b.z >= 0) { float x = m.x - h.x - 95 + U.b.z * (h.x * 2 + 190), gl = .30 * exp(-pow((here.x - x) / 46, 2.)); c = over(float4(float3(.10, .48, 1) * gl, gl), c); }
                c = over(float4(sh), c); O = mix(O, c, in_ * str);
            }
            float hr = .16 * (1 - smoothstep(0., .9, abs(d - .45))) * str; O = over(float4(.02 * hr, .05 * hr, .12 * hr, hr), O);
            if (U.b.y > .01) {
                float bd = clamp(1.9 - abs(d - 4.8) + .5 / sc, 0., 1.); float2 M = h, q = abs(p) - M; float all = 4 * (M.x + M.y), wy; float2 z = clamp(p, -M, M);
                if (q.y > q.x) wy = z.y < 0 ? (z.x >= 0 ? z.x : all + z.x) : M.x + 2 * M.y + (M.x - z.x); else wy = z.x > 0 ? M.x + (z.y + M.y) : 3 * M.x + 2 * M.y + (M.y - z.y);
                float cl = U.b.x >= 1 ? 1 : clamp((U.b.x - wy / all) * 90, 0., 1.), al = bd * cl * U.b.y * str; O = over(float4(float3(.04, .46, 1) * al, al), O);
            }
        }
        return O;
    }

    // MARK: The film frame: the page held in space, with a shadow, the blur of moving, and its ground behind it

    /// frame: size of the frame in film points, page size. rect: where on the target. a: corner, alpha, pixels for a film point, page corner.
    /// veil: what lies over the page while words stand on it. b: page shows, blur, dark, ground's light. c: shadow, flash, samples, whether there is art on the ground.
    struct Stage { float4 frame, rect, a, b, c, ground, tex, a0, b0, a1, b1, veil; };
    constant float D = 1700;

    static float2 hold(float2 q, float4 a, float4 b, thread float &near) {
        float cx = cos(b.y), sx = sin(b.y), cy = cos(b.z), sy = sin(b.z), A = q.x * sy * cx - D * cy, Bq = -q.x * sx, Cc = q.y * sy * cx - D * sy * sx, Dd = -q.y * sx - D * cx;
        float2 e = D * (a.zw - q); float det = A * Dd - Bq * Cc; float2 X = float2(e.x * Dd - Bq * e.y, A * e.y - e.x * Cc) / det; near = D / (D - (X.y * sx - X.x * sy * cx)); return X / b.x + a.xy;
    }

    fragment float4 stage(Full in [[stage_in]], constant Stage &U [[buffer(0)]], texture2d<float> G [[texture(0)]], texture2d<float> art [[texture(1)]]) {
        float2 p = in.at.xy, Fz = U.frame.xy, Pg = U.frame.zw, hf = U.rect.zw * .5, m = U.rect.xy + hf; float d = edge(p - m, hf, U.a.x), Al = U.a.y, K = U.a.z, Pr = U.a.w, pa = U.b.x, bl = U.b.y;
        float s = edge(p - m - float2(0, U.rect.w * .03), hf, U.a.x), sb = U.rect.w * .085; float4 O = float4(0, 0, 0, U.c.x * .42 * (1 - smoothstep(-sb * .6, sb, s)) * Al);
        float in_ = clamp(.5 - d, 0., 1.) * Al; if (in_ <= 0) return O;
        float2 q = (p - m) / K; float3 c = float3(0);
        if (U.ground.a < .995) {
            float2 u = q / Fz * .62 + .5; float j = h1(p) * 6.283, deep = max(0., log2(U.tex.x / 44));
            for (int i = 0; i < 14; i++) { float f = (float(i) + .5) / 14, r = sqrt(f) * .17, a = float(i) * 2.39996 + j; c += G.sample(S, u + float2(cos(a), sin(a)) * r, level(deep)).rgb; }
            c /= 14; c = mix(float3(dot(c, float3(.3, .59, .11))), c, 1.12);
        }
        float v = length(q / Fz * float2(1.5, 1.7)); c = mix(c, U.ground.rgb, U.ground.a); c *= mix(1.04, mix(.66, .9, U.ground.a), smoothstep(.1, 1.2, v)); c *= U.b.w;
        if (U.c.w > .5) { float4 k = art.sample(S, q / Fz + .5, level(0)); c = c * (1 - k.a) + k.rgb; }
        float3 sum = float3(0); float jt = h1(p + .5); int N = int(U.c.z);
        for (int i = 0; i < N; i++) {
            float f = N == 1 ? 1 : (float(i) + jt) / float(N), nr; float4 a = mix(U.a0, U.a1, f), b = mix(U.b0, U.b1, f); float2 g = hold(q, a, b, nr);
            float px = 1 / (b.x * nr * K), e = edge(g - Pg * .5, Pg * .5, Pr); float3 z = c;
            float s1 = edge(g - Pg * .5 - float2(0, 40), Pg * .5 - 16, Pr + 20), s2 = edge(g - Pg * .5 - float2(0, 7), Pg * .5, Pr);
            z *= 1 - pa * (.40 * (1 - smoothstep(-70., 100., s1)) + .18 * (1 - smoothstep(-8., 16., s2)));
            float k = clamp(.5 - e / px, 0., 1.) * pa;
            if (k > 0) {
                float lod = max(0., log2(max(px * U.tex.x / Pg.x, .001)) - .35); float3 t;
                if (bl > .02) { t = float3(0); float j = h1(p) * 6.283; for (int n = 0; n < 16; n++) { float r = sqrt((float(n) + .5) / 16) * bl * 34, an = float(n) * 2.39996 + j; t += G.sample(S, (g + float2(cos(an), sin(an)) * r) / Pg, level(lod + bl * 2.6)).rgb; } t /= 16; }
                else t = G.sample(S, g / Pg, level(lod)).rgb;
                float rim = (1 - smoothstep(0., 1.6 * px + .6, abs(e + .8))) * (.06 + .24 * smoothstep(Pg.y * .5, 0., g.y));
                t = mix(t, U.veil.rgb, U.veil.a); t = mix(t, float3(1), rim); z = mix(z, t, k);
            }
            sum += z;
        }
        c = sum / float(N); c *= 1 - U.b.z; c = mix(c, float3(1, .99, .97), U.c.y); c += (h1(p + 1.7) - .5) / 200;
        return over(float4(clamp(c, 0., 1.) * in_, in_), O);
    }

    // MARK: Words, icons and the pointer

    struct Sprite { float4 size, at, uv, more; };
    struct Spot { float4 at [[position]]; float2 uv; };
    vertex Spot spriteV(uint i [[vertex_id]], constant Sprite &U [[buffer(0)]]) {
        float2 q = float2(i & 1, i >> 1), p = (q - .5) * U.at.zw; float c = cos(U.more.z), s = sin(U.more.z); p = float2(p.x * c - p.y * s, p.x * s + p.y * c) + U.at.xy;
        float2 n = p / U.size.xy * 2 - 1; return { float4(n.x, -n.y, 0, 1), mix(U.uv.xy, U.uv.zw, q) };
    }
    fragment float4 spriteF(Spot in [[stage_in]], constant Sprite &U [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
        float al = U.more.x, bl = U.more.y; if (bl < .02) return t.sample(S, in.uv) * al;
        float4 s = float4(0); for (int i = 0; i < 20; i++) { float r = sqrt((float(i) + .5) / 20) * bl, a = float(i) * 2.39996; s += t.sample(S, in.uv + float2(cos(a), sin(a)) * r / U.size.zw, level(log2(1 + bl * .35))); } return s / 20 * al;
    }

    /// A plain picture, as large as the target.
    fragment float4 plain(Full in [[stage_in]], constant float4 &size [[buffer(0)]], texture2d<float> t [[texture(0)]]) { return t.sample(S, in.at.xy / size.xy); }
    """#
}
