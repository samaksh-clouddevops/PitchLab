import SwiftUI

public struct TechniqueCoachView: View {
    public let report: CompleteVocalTakeReport?
    public let onDismiss: () -> Void
    
    public init(report: CompleteVocalTakeReport?, onDismiss: @escaping () -> Void) {
        self.report = report
        self.onDismiss = onDismiss
    }
    
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header with Score & Dismiss
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("AI Vocal Coach Analysis")
                            .font(.title2.bold())
                        Text(report?.coaching.headline ?? "Analyzing vocal technique...")
                            .font(.headline)
                            .foregroundColor(.purple)
                    }
                    
                    Spacer()
                    
                    if let score = report?.coaching.technique_score {
                        VStack(alignment: .trailing) {
                            Text("\(score)")
                                .font(.system(size: 32, weight: .heavy, design: .rounded))
                                .foregroundColor(score >= 80 ? .green : (score >= 60 ? .orange : .red))
                            Text("Technique Score")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.bottom, 8)
                
                if let r = report {
                    // Coach Message Banner
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: "quote.opening")
                            .font(.title2)
                            .foregroundColor(.purple)
                        
                        Text(r.coaching.coach_message)
                            .font(.callout)
                            .lineSpacing(4)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.12))
                    .cornerRadius(12)
                    
                    // Acoustic Biomarker Cards
                    Text("Acoustic Voice Science Biomarkers")
                        .font(.headline)
                        .padding(.top, 8)
                    
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        biomarkerPill(
                            title: "Phonation Mode",
                            value: r.diagnostics.phonation_mode,
                            detail: r.diagnostics.phonation_description,
                            color: r.diagnostics.phonation_mode.contains("Pressed") ? .red : (r.diagnostics.phonation_mode.contains("Breathy") ? .yellow : .green)
                        )
                        biomarkerPill(
                            title: "Breath Support",
                            value: r.diagnostics.breath_support,
                            detail: "Jitter: \(String(format: "%.2f", r.biomarkers.jitter_local_percent))% (Threshold: <1.0%)",
                            color: r.diagnostics.breath_support.contains("Stable") ? .green : .orange
                        )
                        biomarkerPill(
                            title: "Vibrato Quality",
                            value: r.diagnostics.vibrato_status,
                            detail: "\(String(format: "%.1f", r.biomarkers.vibrato_rate_hz)) Hz • ±\(String(format: "%.0f", r.biomarkers.vibrato_extent_cents))c",
                            color: r.diagnostics.vibrato_status.contains("Natural") ? .green : .purple
                        )
                    }
                    
                    // Key Anatomical & Technique Diagnoses
                    if !r.diagnostics.flaws.isEmpty {
                        Text("Root Causes & What Happened")
                            .font(.headline)
                            .padding(.top, 8)
                        
                        VStack(spacing: 10) {
                            ForEach(r.diagnostics.flaws) { flaw in
                                HStack(alignment: .top, spacing: 12) {
                                    Circle()
                                        .fill(flaw.severity == "High" ? Color.red : Color.orange)
                                        .frame(width: 10, height: 10)
                                        .padding(.top, 5)
                                    
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(flaw.observation)
                                            .font(.subheadline.bold())
                                        Text("Physical Cause: \(flaw.physical_cause)")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        Text("Fix: \(flaw.recommendation)")
                                            .font(.caption)
                                            .foregroundColor(.purple)
                                    }
                                    Spacer()
                                }
                                .padding()
                                .background(Color(NSColor.controlBackgroundColor))
                                .cornerRadius(10)
                            }
                        }
                    }
                    
                    // Prescribed Corrective Exercises
                    Text("Prescribed Vocal Exercises")
                        .font(.headline)
                        .padding(.top, 8)
                    
                    VStack(spacing: 12) {
                        ForEach(r.coaching.prescribed_exercises) { ex in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(ex.name)
                                        .font(.headline)
                                        .foregroundColor(.primary)
                                    Spacer()
                                    Label("\(ex.duration_minutes) mins", systemImage: "timer")
                                        .font(.caption.monospaced())
                                        .foregroundColor(.secondary)
                                }
                                
                                Text(ex.instructions)
                                    .font(.callout)
                                
                                HStack {
                                    Text("Benefit:")
                                        .font(.caption.bold())
                                        .foregroundColor(.secondary)
                                    Text(ex.target_benefit)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding()
                            .background(Color.purple.opacity(0.08))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.purple.opacity(0.3), lineWidth: 1))
                            .cornerRadius(12)
                        }
                    }
                }
                
                Button(action: onDismiss) {
                    Text("Return to Practice")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .padding(.top, 12)
            }
            .padding()
        }
        .frame(minWidth: 540, maxWidth: 650, minHeight: 600, maxHeight: 750)
    }
    
    private func biomarkerPill(title: String, value: String, detail: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.headline)
                .foregroundColor(color)
            Text(detail)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(10)
    }
}
