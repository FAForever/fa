{% unit daa0206 %}
Mercy: T2 Guided Missile
{% endunit %}
Fix the Mercy flying past its target and circling for 10 to 15 seconds when ordered to attack from outside its range, such as an ACU at the range of mobile anti-air. A shot that the Mercy fired the moment its target came into range could launch without a target, and its 10 second reload then kept it from firing again. The Mercy can now also aim steeply down, so an attack ordered from above the target fires sooner (#7456).
- Kamikaze:
    - Reload after a failed shot: 10s -> 0s
    - Downward aim angle: 40 -> 90
