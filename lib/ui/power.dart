part of '../main.dart';

class Power extends StatelessWidget {
  final double d;
  final String label;
  final bool busy, on;
  final VoidCallback? tap;
  const Power({
    super.key,
    required this.d,
    required this.label,
    required this.busy,
    required this.on,
    this.tap,
  });
  @override
  Widget build(BuildContext context) {
    final color = on ? mint : const Color(0xffffecdf);
    return Semantics(
      button: true,
      label: label,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          for (double spread in <double>[35, 18, 7])
            Positioned(
              top: -spread,
              bottom: -spread,
              left: -spread,
              right: -spread,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color.withValues(alpha: spread == 7 ? .13 : .035),
                    border: Border.all(
                      color: color.withValues(alpha: spread == 35 ? .20 : .42),
                    ),
                  ),
                ),
              ),
            ),
          AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 340),
            width: d,
            height: d,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: .33),
                  blurRadius: 38,
                  spreadRadius: 5,
                ),
                const BoxShadow(
                  color: Color(0x37242f59),
                  offset: Offset(0, 7),
                  blurRadius: 15,
                ),
              ],
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: on
                    ? [const Color(0xffd4fff3), mint]
                    : [const Color(0xfffffaf6), const Color(0xffffc6a9)],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: .8),
                width: 2,
              ),
            ),
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              child: InkWell(
                onTap: tap,
                customBorder: const CircleBorder(),
                focusColor: blue.withValues(alpha: .55),
                child: ExcludeSemantics(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (busy)
                        const CircularProgressIndicator(
                          color: bg,
                          strokeWidth: 3,
                        )
                      else
                        Icon(
                          L.power,
                          size: d * .33,
                          color: const Color(0xff1b2342),
                        ),
                      SizedBox(height: d * .055),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: FittedBox(
                          child: txt(
                            label,
                            15,
                            const Color(0xff1c2444),
                            FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
