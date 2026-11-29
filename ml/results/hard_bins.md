| bin | hit rate, default test | knob levels the model weights most |
|---|---:|---|
| `cg_closure.x_shape.<auto[AXI4_READ],fixed,b1,two>` | 0.7% | size=narrow (+2.3), length=short (+0.9), burst=wrapfix (+0.7) |
| `cg_race.cp_old.hit` | 1.3% | length=long (+0.9), window=on (+0.9), burst=incr (+0.5) |
| `cg_closure.x_shape.<auto[AXI4_READ],fixed,b2,four>` | 1.3% | burst=mix (+1.4), burst=wrapfix (+1.2), length=mixed (+0.8) |
| `cg_closure.x_shape.<auto[AXI4_WRITE],fixed,b2,four>` | 1.3% | length=short (+0.6), burst=wrapfix (+0.4), burst=mix (+0.2) |
| `cg_closure.x_shape.<auto[AXI4_WRITE],fixed,b2,eight>` | 2.0% | length=long (+1.8), length=mixed (+1.7), size=narrow (+1.1) |
| `cg_closure.x_shape.<auto[AXI4_READ],fixed,b1,four>` | 2.7% | burst=mix (+0.9), length=mixed (+0.7), size=narrow (+0.5) |
| `cg_closure.x_shape.<auto[AXI4_WRITE],fixed,b2,two>` | 2.7% | length=short (+1.1), size=narrow (+0.7), burst=wrapfix (+0.7) |
| `cg_closure.x_shape.<auto[AXI4_WRITE],fixed,b1,four>` | 3.3% | size=narrow (+2.3), length=short (+1.8), length=mixed (+0.6) |
