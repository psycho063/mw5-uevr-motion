#pragma once
#include <cstdint>
#include <string>

namespace mw5 {
constexpr double pi = 3.14159265358979323846;
constexpr double gravity = 9.80665;
struct Vec3 {
    double x{}, y{}, z{};
    Vec3 operator+(Vec3 b) const { return {x+b.x,y+b.y,z+b.z}; }
    Vec3 operator-(Vec3 b) const { return {x-b.x,y-b.y,z-b.z}; }
    Vec3 operator*(double k) const { return {x*k,y*k,z*k}; }
    double length() const;
    bool finite() const;
};
struct Quat {
    double x{}, y{}, z{}, w{1};
    Vec3 rotate(Vec3 v) const;
    Vec3 unrotate(Vec3 v) const { return conjugate().rotate(v); }
    Quat conjugate() const { return {-x,-y,-z,w}; }
    Quat operator*(Quat b) const; // applies b first, then this
    static Quat yaw(double radians);
    bool normalize();
};
// Jump jet states as the game reports them (EJumpJetState).
enum JumpJetState : int32_t { JetsInactive=0, JetsWarmup=1, JetsActive=2, JetsCooldown=3 };

// One game tick. The game gives no velocities: the sampler derives them from
// the cockpit transform. Unreal world axes: X=forward, Y=right, Z=up.
struct Sample {
    uint64_t identity{}, timestampMs{};
    double dt{};
    bool valid{}, paused{}, controlled{};
    Vec3 position{}; // metres
    Quat rotation{};
    float throttle{}, gameSpeedKmh{}, maxSpeedKmh{}, heatPercent{};
    bool mascInstalled{}, mascEngaged{}, jetsInstalled{};
    // The verdict of the game on the mech: dead or not, and the EMechCauseOfDeath
    // flags. deathKnown is false when the game offers no such function.
    bool dead{}, deathKnown{};
    // Bit 0: the last armour hit on the left torso came from behind; bit 1: the right torso.
    uint8_t torsoRearHit{};
    // Footsteps from the animation: how often each foot has come down since the
    // mech was entered. stepsKnown is false when the animation cannot be read.
    uint32_t leftSteps{}, rightSteps{};
    bool stepsKnown{};
    // In the air, as the game says (falling, with or without jump jets).
    // airborneKnown is false when the game cannot be asked.
    bool airborne{}, airborneKnown{};
    uint8_t deathCause{};
    int32_t mascType{}, jetState{};
    float mascGauge{}, mascWarningPoint{}, mascDamagePoint{};
    // Cockpit height above the mech's own root, metres. Only read from the game
    // when gait learning is on; the sampler does not use it.
    float bodyHeightM{};
    bool bodyHeightValid{};
};
// How one chassis walks and runs, from its first-person animations: how far the
// pelvis travels up and down per step, how long a cycle lasts, and the speeds at
// which the game plays each cycle. Between those speeds it cross-fades the two.
struct Gait {
    double walkBounceM{}, runBounceM{}; // pelvis travel per step, metres; 0 = unknown chassis
    double walkCycleS{2}, runCycleS{1};
    double walkSpeedKmh{14.4}, runSpeedKmh{100.8};
    int stepsPerCycle{2};
    bool known() const { return walkBounceM>0||runBounceM>0; }
};
struct Stride { double blend{}, stepsPerSecond{}, bounceM{}; }; // bounceM is pelvis travel
struct Settings {
    // The cockpit socket's forward axis is not the mech's; this turns it to match.
    double yawOffsetDeg{-90};
    // Low-pass cutoffs in Hz, 0 = off. The 2 Hz defaults approximate SpaceMonkey's
    // stock UEVR filter (a per-frame gain of about 0.13 at 90 fps) at any frame rate.
    double positionHz{2}, velocityHz{2}, accelerationHz{2}, angularHz{2};
    // The walk cycle bounces the cockpit hard on fast mechs. heaveGain scales the
    // vertical acceleration; heaveLimitG then bends it towards a ceiling it never
    // exceeds, so footfalls stay but peaks are squeezed. 0 = no ceiling.
    double heaveGain{1}, heaveLimitG{6};
    // Comfort cap on the running bounce, peak G; 0 = off. From the gait and the
    // ground speed the sampler predicts how hard the bounce is and scales the
    // heave so it never exceeds this. Below the speed where a mech reaches the
    // level its bounce is untouched. Jumps and landings are not capped.
    double heaveComfortG{3};
    Gait gait{};
    // The cockpit travels about this share of the animation's pelvis travel.
    double bounceRatio{0.75};
    // Backstop for what the prediction cannot know (unknown chassis, limping): a
    // slow limiter that eases the heave down while it stays above 1.25 times the
    // comfort level on the ground.
    bool heaveSafetyNet{true};
    // Cadence factor. The cap holds the bounce at one level however fast the
    // steps come, and twice the hits a second at the same G is rattle. So all
    // running heave is scaled by the step rate: untouched up to cadenceStart
    // steps a second, down to cadenceMin of it at cadenceFull. A mech takes about
    // one step a second at a slow walk and two at a full run. Jumps and landings
    // are not scaled.
    bool heaveCadence{true};
    double cadenceStart{1.4}, cadenceFull{2.0}, cadenceMin{0.5};
    // Jump scaling. Left alone, every lift-off and every landing from more than a
    // hop arrives at about the same strength. So while the mech is in the air and
    // just after it lands, the soft ceiling (heaveLimitG) is scaled by a share:
    // for the landing, landingMinShare up to a fall speed of landingSoftMps,
    // rising to 1 at landingFullMps; for the lift-off, liftOffShare. Nothing is
    // ever sent harder than without it.
    bool jumpScale{true};
    double landingMinShare{0.4}, landingSoftMps{8}, landingFullMps{30}, liftOffShare{0.75};
    double maxAccelerationG{10}, maxAngularSpeedDeg{720};
    double teleportDistanceM{10}, maxDeltaSeconds{0.1};
    double eventHoldSeconds{0.1}; // minimum time event flags stay set; 0 = one sample
    double rollSign{1}, pitchSign{1}, yawSign{1};
    double lateralSign{1}, verticalSign{1}, longitudinalSign{1};
};
struct Frame {
    uint32_t Sequence{}, TimestampMS{};
    float DeltaTime{};
    int32_t Paused{}, OutputActive{}, FrameValid{}, Stale{};
    uint32_t PhysicsDiscontinuityCounter{};
    float SpeedMps{}, SpeedKmh{}; // derived from cockpit movement
    float GroundSpeedKmh{}; // horizontal part of it; drives the gait prediction
    // Comfort cap diagnostics: predicted bounce before the cap (peak G, 0 for an
    // unknown chassis), the factor applied for it and the safety net's gain.
    float BouncePeakG{}, HeaveFactor{1}, SafetyGain{1};
    // Step rate (steps a second, 0 if unknown) and the cadence factor applied for it.
    float StepsPerSecond{}, CadenceFactor{1};
    // Jump scaling: in the air or not, the fastest fall of this jump so far (m/s)
    // and the share of the heave limit in force.
    int32_t Airborne{};
    float FallSpeedMps{}, JumpShare{1};
    int32_t GaitKnown{};
    float GameSpeedKmh{}, MaxSpeedKmh{}, Throttle{}; // as the game reports them
    // X=lateral/right, Y=vertical/up, Z=longitudinal/forward.
    float LocalVelocityX{}, LocalVelocityY{}, LocalVelocityZ{};
    float LocalAccelerationX{}, LocalAccelerationY{}, LocalAccelerationZ{};
    float GForceLateral{}, GForceVertical{}, GForceLongitudinal{};
    float RollDegrees{}, PitchDegrees{}, YawDegrees{}; // pitch nose-up, roll right-down
    float RollSpeed{}, PitchSpeed{}, YawSpeed{}; // rad/s
    float RollAcceleration{}, PitchAcceleration{}, YawAcceleration{}; // rad/s^2
    float PositionX{}, PositionY{}, PositionZ{}; // Unreal world, metres
    int32_t MascInstalled{}, MascEngaged{}, MascStarted{}, MascEnded{}, MascType{};
    float MascGauge{}, MascWarningPoint{}, MascDamagePoint{};
    int32_t JumpJetsInstalled{}, JumpJetState{}, JumpStarted{}, JumpEnded{};
    float HeatPercent{};
    int32_t MechDead{}, DeathCause{}, DeathKnown{}, TorsoRearHit{};
    uint32_t LeftSteps{}, RightSteps{};
    int32_t StepsKnown{};
};
class Sampler {
public:
    Frame update(Sample s, const Settings& settings);
    void reset();
private:
    Sample previous{};
    Vec3 position{}, velocity{}, acceleration{}, rates{};
    bool hasPrevious{}, hasVelocity{}, hasRates{};
    double mascStartHold{}, mascEndHold{}, jumpStartHold{}, jumpEndHold{};
    double jumpEase{}, heaveEnvelope{}, safetyGain{1};
    // Step rate measured from the feet, for a chassis without gait data.
    uint32_t stepTotal{};double stepTimer{-1}, stepRate{};bool stepSeen{};
    // Jump scaling: time in the air, the fastest fall, the time left of the
    // landing and lift-off windows.
    double airTime{}, sinkPeak{}, landingHold{}, liftHold{};int lastJets{};bool jetJump{};
    uint32_t sequence{}, discontinuities{};
};
// Step rhythm and pelvis travel of a mech moving at speedKmh.
Stride stride(const Gait& gait, double speedKmh);
// Share of a wobble at `hz` that survives the sampler's position, velocity and
// acceleration smoothing.
double smoothing_loss(double hz, const Settings& settings);
// Peak vertical acceleration (m/s^2) the running bounce puts into the heave the
// sampler sends, before the comfort cap and the soft ceiling. 0 if unknown.
double bounce_peak(double speedKmh, const Settings& settings);
// The factor that keeps that bounce at or below the comfort level; 1 when it
// already is, when the chassis is unknown or when the cap is off.
double comfort_factor(double speedKmh, const Settings& settings);
// The factor that softens all running heave as the steps come faster: 1 up to
// cadenceStart steps a second, falling to cadenceMin at cadenceFull and beyond.
double cadence_factor(double stepsPerSecond, const Settings& settings);
// The share of the heave limit a landing gets after falling at fallMps.
double landing_share(double fallMps, const Settings& settings);
// Moves the settings that shape the motion (heave levels and gain, smoothing)
// from their live values towards `target` over about a second, so a change made
// while the game runs never steps the platform. Everything else is taken from
// `target` at once, and so is a value that switches a feature off or on (0).
void ease_settings(Settings& live, const Settings& target, double dt);
Frame neutral(Frame f, bool stale=false);
std::string json(const Frame& f);
}
