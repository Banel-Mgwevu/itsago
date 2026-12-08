import 'interviewer_state.dart';
import 'viseme.dart';

/// Everything a renderer needs to draw one frame, independent of how it
/// draws (vector paths or sprite frames). One instance is reused every
/// frame, so there are no per-frame allocations.
class InterviewerPose {
  InterviewerState state = InterviewerState.connecting;
  InterviewerStyle style = InterviewerStyle.friendly;

  // Head (radians) and body.
  double headYaw = 0; // + turns to her left (viewer's right)
  double headPitch = 0; // + nods down
  double headRoll = 0; // + tilts toward viewer's right
  double breath = 0; // 0..1 inhale amount

  // Eyes.
  double gazeX = 0; // -1..1, + = viewer's right
  double gazeY = 0; // -1..1, + = down
  double blink = 0; // 0 open .. 1 closed

  // Expression (0..1 unless noted).
  double smile = 0;
  double browRaise = 0; // 0..1 lift
  double browFurrow = 0; // 0..1 inner brows down and together
  double cheek = 0; // cheek lift / eye squint from smiling

  /// -1 when not waving, else 0..1 progress of the goodbye wave.
  double wave = -1;

  final MouthPose mouth = MouthPose();

  /// Whether the mouth is driven by speech this frame.
  bool talking = false;

  void copyFrom(InterviewerPose o) {
    state = o.state;
    style = o.style;
    headYaw = o.headYaw;
    headPitch = o.headPitch;
    headRoll = o.headRoll;
    breath = o.breath;
    gazeX = o.gazeX;
    gazeY = o.gazeY;
    blink = o.blink;
    smile = o.smile;
    browRaise = o.browRaise;
    browFurrow = o.browFurrow;
    cheek = o.cheek;
    wave = o.wave;
    mouth.setFrom(o.mouth);
    talking = o.talking;
  }
}
