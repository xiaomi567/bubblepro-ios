package com.ryanheise.just_audio;

import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.BaseAudioProcessor;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.nio.ShortBuffer;

/**
 * HxCore 软件音频引擎（DSP）。
 *
 * vivo / iQOO（OriginOS、Funtouch）、部分华为 / 荣耀机型对第三方 App 关闭了
 * 系统音频效果器：`new Equalizer(0, session)` 直接抛
 * 「Cannot initialize effect engine, Error -3」。这类 ROM 上无法通过
 * android.media.audiofx 做任何调音。
 *
 * 于是把调音搬到解码后的 PCM 上：本处理器插在 ExoPlayer 的 AudioSink 里，
 * 用 5 段参数均衡（RBJ peaking biquad）+ 前级增益 + 软限幅，
 * 纯软件实现，不依赖系统效果器，任何机型都能生效。
 *
 * 线程模型：参数由 Dart 侧（MethodChannel）随时写入 volatile 静态字段，
 * 音频线程在每个 buffer 开始时检查版本号并重算系数，全程无锁、无分配。
 *
 * 实例模型：ExoPlayer 每次重建 AudioSink 都会 new 一个新的处理器
 * （同一个 processor 不能被两条管线复用），新实例自动继承当前参数。
 */
public final class HxEqProcessor extends BaseAudioProcessor {

    /** 曲线锚点（Hz），与 Dart 侧 kSfxAnchors 一致 */
    private static final double[] FREQS = {60.0, 230.0, 910.0, 3600.0, 14000.0};
    private static final double[] QS = {0.9, 1.0, 1.1, 1.15, 0.8};
    private static final int BANDS = 5;

    /** 参数全局副本：新实例创建时继承，避免重建管线后调音失效 */
    private static volatile float[] sBandDb = new float[]{0f, 0f, 0f, 0f, 0f};
    private static volatile float sPreGainDb = 0f;

    /** 当前正在工作的实例（最后创建的那个 sink） */
    private static volatile HxEqProcessor sActive;

    // ---- 参数（跨线程） ----
    private volatile float[] bandDb;
    private volatile float preGainDb;
    private volatile boolean enabled;
    private volatile int paramVersion;

    // ---- 音频线程私有状态 ----
    private int appliedVersion = -1;
    private int sampleRate = 44100;
    private int channels = 2;
    private int encoding = C.ENCODING_PCM_16BIT;
    private double preGain = 1.0;
    private final double[] b0 = new double[BANDS];
    private final double[] b1 = new double[BANDS];
    private final double[] b2 = new double[BANDS];
    private final double[] a1 = new double[BANDS];
    private final double[] a2 = new double[BANDS];
    private double[][] z1 = new double[2][BANDS];
    private double[][] z2 = new double[2][BANDS];

    // ---- 限幅器（包络跟随，不是逐样本硬压） ----
    /** 限幅阈值：低于它完全线性，绝不产生额外失真 */
    private static final float LIMIT = 0.96f;
    /** 峰值包络（线性），两声道共用，保持声像稳定 */
    private float env = 0f;
    /** 限幅增益（平滑后），避免增益突变产生咔哒声 */
    private float gainSm = 1f;
    /** 包络释放系数（150ms） */
    private float relK = 0.0005f;
    /** 限幅增益的收敛速度：压 3ms、放 250ms */
    private float gAtt = 0.008f;
    private float gRel = 0.0001f;

    public HxEqProcessor() {
        bandDb = sBandDb.clone();
        preGainDb = sPreGainDb;
        enabled = computeEnabled(bandDb, preGainDb);
        sActive = this;
    }

    /** Dart 侧下发：5 段增益（dB）与整体响度补偿（dB）。 */
    public static void setParams(float[] db, float preDb) {
        if (db != null && db.length == BANDS) {
            sBandDb = db.clone();
        }
        sPreGainDb = preDb;
        final float[] copy = sBandDb;
        final boolean on = computeEnabled(copy, preDb);
        final HxEqProcessor a = sActive;
        if (a != null) {
            a.bandDb = copy.clone();
            a.preGainDb = preDb;
            a.enabled = on;
            a.paramVersion++;
        }
    }

    /** 关闭处理（原声直出）。 */
    public static void bypass() {
        setParams(new float[]{0f, 0f, 0f, 0f, 0f}, 0f);
    }

    private static boolean computeEnabled(float[] db, float preDb) {
        if (preDb != 0f) {
            return true;
        }
        for (int i = 0; i < BANDS && i < db.length; i++) {
            if (Math.abs(db[i]) > 0.01f) {
                return true;
            }
        }
        return false;
    }

    @Override
    protected AudioProcessor.AudioFormat onConfigure(AudioProcessor.AudioFormat input)
            throws AudioProcessor.UnhandledAudioFormatException {
        if (input.encoding != C.ENCODING_PCM_16BIT
                && input.encoding != C.ENCODING_PCM_FLOAT) {
            throw new AudioProcessor.UnhandledAudioFormatException(input);
        }
        sampleRate = input.sampleRate;
        encoding = input.encoding;
        relK = (float) (1.0 - Math.exp(-1.0 / (sampleRate * 0.250)));
        gAtt = (float) (1.0 - Math.exp(-1.0 / (sampleRate * 0.003)));
        gRel = (float) (1.0 - Math.exp(-1.0 / (sampleRate * 0.250)));
        channels = Math.max(1, Math.min(8, input.channelCount));
        if (z1.length < channels) {
            z1 = new double[channels][BANDS];
            z2 = new double[channels][BANDS];
        }
        appliedVersion = -1;
        maybeUpdateParams();
        return input;
    }

    @Override
    protected void onFlush() {
        clearState();
        appliedVersion = -1;
        maybeUpdateParams();
    }

    @Override
    protected void onReset() {
        clearState();
        appliedVersion = -1;
    }

    private void clearState() {
        env = 0f;
        gainSm = 1f;
        for (int c = 0; c < z1.length; c++) {
            for (int i = 0; i < BANDS; i++) {
                z1[c][i] = 0;
                z2[c][i] = 0;
            }
        }
    }

    private void maybeUpdateParams() {
        final int v = paramVersion;
        if (v == appliedVersion) {
            return;
        }
        appliedVersion = v;
        preGain = Math.pow(10.0, preGainDb / 20.0);
        final float[] db = bandDb;
        for (int i = 0; i < BANDS; i++) {
            computePeaking(i, FREQS[i], db[i], QS[i], sampleRate);
        }
    }

    /** RBJ cookbook peaking EQ，系数按 a0 归一化。 */
    private void computePeaking(int i, double f0, double gainDb, double q, int fs) {
        if (Math.abs(gainDb) < 0.01 || f0 > fs * 0.45) {
            // 增益为 0 或频率超过奈奎斯特一半：直通，避免系数发散
            b0[i] = 1.0;
            b1[i] = 0.0;
            b2[i] = 0.0;
            a1[i] = 0.0;
            a2[i] = 0.0;
            return;
        }
        final double A = Math.pow(10.0, gainDb / 40.0);
        final double w0 = 2.0 * Math.PI * f0 / fs;
        final double cosW = Math.cos(w0);
        final double alpha = Math.sin(w0) / (2.0 * q);

        final double nb0 = 1.0 + alpha * A;
        final double nb1 = -2.0 * cosW;
        final double nb2 = 1.0 - alpha * A;
        final double a0 = 1.0 + alpha / A;
        final double na1 = -2.0 * cosW;
        final double na2 = 1.0 - alpha / A;

        b0[i] = nb0 / a0;
        b1[i] = nb1 / a0;
        b2[i] = nb2 / a0;
        a1[i] = na1 / a0;
        a2[i] = na2 / a0;
    }

    /**
     * 最后一道保险：只有信号已经超过 0.98 才会碰到这里，
     * 正常情况下永远不触发，所以不会带来「沙」的非线性失真。
     */
    private static float guardClip(float x) {
        final float t = 0.99f;
        if (x > t) {
            return t + (1f - t) * (float) Math.tanh((x - t) / (1f - t));
        }
        if (x < -t) {
            return -t - (1f - t) * (float) Math.tanh((-x - t) / (1f - t));
        }
        return x;
    }

    /**
     * 单样本处理：5 段 biquad → 前级增益 → 包络限幅。
     *
     * 限幅不是逐样本改波形（那样会把正弦压成方波，听起来就是「沙」），
     * 而是跟踪峰值包络，用一条缓慢变化的增益曲线把整体电平压回阈值内：
     * 波形形状不变，只有整体电平随包络起伏，听感是「更响但依然是原声」。
     */
    private float process(int ch, float x) {
        double v = x * preGain;
        for (int i = 0; i < BANDS; i++) {
            final double y = b0[i] * v + z1[ch][i];
            z1[ch][i] = b1[i] * v - a1[i] * y + z2[ch][i];
            z2[ch][i] = b2[i] * v - a2[i] * y;
            v = y;
        }
        final float xp = (float) v;
        final float a = xp < 0 ? -xp : xp;
        // 峰值保持 + 慢释放：稳态正弦下 env 恒定，增益也就恒定，
        // 不会出现「逐样本压波形」那种 AM 失真（听感上的沙、毛刺）。
        if (a > env) {
            env = a;
        } else {
            env += (a - env) * relK;
        }
        final float target = env > LIMIT ? LIMIT / env : 1f;
        gainSm += (target - gainSm) * (target < gainSm ? gAtt : gRel);
        return guardClip(xp * gainSm);
    }

    @Override
    public void queueInput(ByteBuffer inputBuffer) {
        final int remaining = inputBuffer.remaining();
        if (remaining <= 0) {
            return;
        }
        final int frameBytes = channels * (encoding == C.ENCODING_PCM_FLOAT ? 4 : 2);
        final int usable = (remaining / frameBytes) * frameBytes;
        final int tail = remaining - usable;

        final ByteBuffer out = replaceOutputBuffer(remaining);
        out.order(ByteOrder.nativeOrder());
        maybeUpdateParams();

        final boolean active = enabled;
        if (usable > 0) {
            final ByteBuffer in = inputBuffer.duplicate().order(ByteOrder.nativeOrder());
            in.limit(in.position() + usable);
            final int frames = usable / frameBytes;
            if (encoding == C.ENCODING_PCM_FLOAT) {
                final FloatBuffer fb = in.asFloatBuffer();
                for (int f = 0; f < frames; f++) {
                    for (int c = 0; c < channels; c++) {
                        final float x = fb.get();
                        final float y = active && c < 2 ? process(c, x) : x;
                        out.putFloat(y);
                    }
                }
            } else {
                final ShortBuffer sb = in.asShortBuffer();
                for (int f = 0; f < frames; f++) {
                    for (int c = 0; c < channels; c++) {
                        final float x = sb.get() / 32768f;
                        final float y = active && c < 2 ? process(c, x) : x;
                        int s = Math.round(y * 32767f);
                        if (s > 32767) {
                            s = 32767;
                        } else if (s < -32768) {
                            s = -32768;
                        }
                        out.putShort((short) s);
                    }
                }
            }
        }
        if (tail > 0) {
            // 不足一帧的尾部字节原样透传
            final ByteBuffer rest = inputBuffer.duplicate().order(ByteOrder.nativeOrder());
            rest.position(inputBuffer.position() + usable);
            rest.limit(inputBuffer.limit());
            out.put(rest);
        }
        out.flip();
        inputBuffer.position(inputBuffer.limit());
    }
}
