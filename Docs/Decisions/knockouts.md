# Knockouts: a design study

Scadretto's defining moment is a round trip. You take hold of a feature in the viewport, one number in handwritten OpenSCAD changes, and the worker proves the result. Most of what you grab is absence. A mounting plate is a block minus four bores, and the bores are what you edit. The [previous study](machinists-caliper.md) measured, traced and compared that edit. This study asks how the edit can feel like handling a real object without becoming less exact.

## 1. Typecase

**Inspiration.** Delicious Library made records feel like objects on a shelf. In Scadretto the source text is the record, and each geometric number in it is a physical setting.

**Before.** Literals that drive the picked feature sit on a faint brass slug in the editor, like metal sorts locked in a composing stick. A value derived from an expression, such as `pitch * i`, raises the variable's own definition instead, so the slug always marks the bytes a drag will rewrite. Other numbers stay plain text.

**During.** Drag a bore in the viewport and the bound literal rises from the line. Its digits roll like an odometer and carry at 9 to 0. When `4` becomes `10`, the rest of the line slides over by one character width on a spring, and the characters before it stay put.

**After.** On release the slug presses back into the page and the digits darken briefly, like the bite of a letterpress impression. Undo rolls the digits back.

**Show someone.** Pull one hole wider and watch the code count up under your hand.

**Everyday clarity.** At rest the editor is ordinary text, and only live bindings get relief. Typing into a slug edits it like any other text. With Reduce Motion the value changes in place.

**Risk.** The joy happens in the editor while your eyes are on the part. It decorates the binding but doesn't change what you are holding.

## 2. Knockouts

**Inspiration.** AppZapper made its one destructive verb, the zap, feel physical and final. Scadretto's main verb is `difference()`. Here, the material a hole removes becomes something you can hold.

**Before.** Pick a bore. Every subtracted operand driven by the same property rises out of the part as smoked mint glass. They leave one after another in loop order, with a soft ascending note each. A contact shadow and a dashed plumb line tie each one to its hole. The brass part underneath is still the last proven evaluation.

**During.** Grab a knockout's wall and pull. Diameter knockouts swell together. Pitch and offset drags slide each occurrence by its traced share of the change. The original grip under the knockouts still works, and so do the inspector and keyboard entry.

**After.** Release commits one checked source edit, and all the affected knockouts punch into the part at once, like a gang punch. They stay down until the worker returns the proven mesh. Then the new holes appear under them, a ring spreads from each hole, and the knockouts spring back up with a thump and a haptic tick. If the edit fails, they rise quietly with a duller sound. Escape seats them back into their holes.

**Show someone.** Drag one hole from 4 to 7.5. Four glass slugs swell, slam into the plate, and come back up out of four bigger holes.

**Everyday clarity.** Nothing moves at rest. The punch waits for the proof, so the motion never claims more than the worker has confirmed.

## 3. Proof Sheet

**Inspiration.** Disco turned the wait of burning a disc into a show, with smoke rising off the window. Scadretto has a wait too: evaluation.

**Before.** A collapsed strip under the viewport holds a contact print of each proven state, captioned with its edit, such as `hole_d 4 → 5`.

**During.** A drag shows the proposal as wet ink: dark, glossy outlines with a slight ripple. When the worker answers, the new part develops from the edited feature outward, like a print in a tray. A slow evaluation simply keeps developing, so the wait has a visible place to happen. A failed one leaves a blank frame marked with the diagnostic instead of a print.

**After.** The new print slides onto the strip. Scrubbing the strip flips the model through its proven past. Return restores a past state as a new undoable edit.

**Show someone.** Make five edits, then scrub back through them like a flip book.

**Everyday clarity.** The strip stays collapsed until you open it, and the developing effect lasts only as long as the evaluation. With Reduce Motion the new part replaces the old one with a short crossfade.

**Risk.** It is mostly a history tool. Keeping a print of every state costs memory on large models, and the delight sits in the after rather than in the hands.

## Committed: Knockouts

Knockouts changes the thing being edited, not just how an edit is confirmed. A hole is an absence. Showing the removed material as a solid object gives your hand a target several times larger than a grip. It also shows exactly what each cutter removes, and which other holes share the value, before anything changes. It suits OpenSCAD, where `difference()` dominates real parts, and the worker already reports every subtracted operand with its world matrix.

The honesty rule decided the motion. A knockout is only a proposal surface. The brass part is always the last proven result, and the punch holds at the bottom until the worker's mesh arrives. On a slow evaluation the knockouts stay down, and the stale dim appears only after 0.4 seconds. The rise is therefore the confirmation, and you can feel it without reading a status label.

The implementation includes:

- **The glass.** A depth prepass leaves one clean layer of glass with a Fresnel rim.
- **The lift.** Knockouts lift along their own local Z axis, so they also leave side walls correctly, spaced 35 ms apart in iteration order.
- **Live drags.** Diameter drags swell the knockouts in real time, and pitch drags slide them.
- **The punch.** A spring that is still moving fast when it stops dead at the bottom. A proven punch rises with a kick, a rejected one rises without a bounce.
- **The proof.** Rings spread from the new holes and the punch sounds, with haptics.
- **Lift All Knockouts (⇧⌘K).** Shows every cutter in the part. Clicking one selects it.
- **Sound.** Synthesized notes for the lift, punch, rejection and seating. They follow the system's interface sound setting and a View menu toggle.
- **Accessibility.** Reduce Motion replaces all travel with immediate states, and Increase Contrast strengthens the glass.

Small, tested rules keep this calm in daily use. A new evaluation for the same selection continues the knockouts already in the air rather than lifting them again, and turning Lift All off leaves the selected knockouts where they are. A click that loses a race with a redraw still selects. Only a property that drives a subtracted operand lifts anything. The shared-source constellation's rays follow knockouts into the air, a cutter whose origin is a corner lifts about its own middle, and the caliper's receipt stays out of the way of a punch.

## What I deliberately did not do

- **No machine-shop theater.** I added no sparks, metal shavings, screen shake or reskinned chrome. Everything comes from the material's own behavior: mass, a spring, a shadow and one ring.
- **No idle animation.** Knockouts appear only for a selection or for Lift All, and they stop moving once they settle.
- **No optimistic geometry.** The swelling knockouts preview the edit. The part itself never changes before the worker proves it.
- **No new editing model.** Knockouts produce the same checked patch, the same single undo step and the same handles as before. The caliper, inspector and keyboard entry still work.
- **No Typecase or Proof Sheet code.** Both are strong, but each would divide attention from the defining moment.
- **No forced sound.** Sound follows the system setting and can be turned off in one place.
