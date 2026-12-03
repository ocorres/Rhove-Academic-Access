import Foundation

enum DemoData {
    // Names, distances, difficulty, pets, and parking follow the supplied test fixtures.
    // Ratings/elevation/accessibility are illustrative test values, not verified trail guidance.
    static let trails: [Trail] = [
        Trail(id: "alum", name: "Alum Rock Loop", city: "San Jose, CA", park: "Alum Rock Park",
              miles: 3.1, elevationFeet: 420, difficulty: .easy, dogsAllowed: true, accessible: true,
              rating: 4.6, latitude: 37.396, longitude: -121.801, image: "forest",
              summary: "An easy-going introduction to getting outdoors. Explore shade, open views, and a little room to slow down.",
              parking: "Large free lot", tags: ["Scenery", "Social connection", "Spirituality"]),
        Trail(id: "mission", name: "Mission Peak Trail", city: "Fremont, CA", park: "Mission Peak Regional Preserve",
              miles: 6.2, elevationFeet: 2100, difficulty: .hard, dogsAllowed: true, accessible: false,
              rating: 4.8, latitude: 37.504, longitude: -121.880, image: "ridge",
              summary: "A summit-focused outing for hikers looking for a challenge and expansive views. Leave time to enjoy the climb.",
              parking: "Small lot, fills by 8:00 AM", tags: ["Health", "Photos & videos", "Exploration"]),
        Trail(id: "rancho", name: "Rancho San Antonio Loop", city: "Cupertino, CA", park: "Rancho San Antonio Preserve",
              miles: 4.5, elevationFeet: 650, difficulty: .moderate, dogsAllowed: false, accessible: false,
              rating: 4.7, latitude: 37.332, longitude: -122.087, image: "woods",
              summary: "Find your pace on a longer nature outing. A chance to recharge, explore, and share time outside.",
              parking: "Large free lot", tags: ["Health", "Spirituality", "Social connection"]),
        Trail(id: "peaks", name: "High Peaks Trail", city: "Pinnacles National Park, CA", park: "Pinnacles National Park",
              miles: 5.3, elevationFeet: 1325, difficulty: .hard, dogsAllowed: false, accessible: false,
              rating: 4.9, latitude: 36.483, longitude: -121.180, image: "summit",
              summary: "A more demanding adventure with dramatic scenery. Make space for preparation and a full day outdoors.",
              parking: "Paid lot at visitor center", tags: ["Scenery", "Exploration", "Photos & videos"])
    ]

    static let posts: [TrailPost] = [
        TrailPost(id: "alum-1", trailID: "alum", title: "A little less scrolling. A little more outside.", caption: "Start with a trail that fits your pace.", image: "forest"),
        TrailPost(id: "mission-1", trailID: "mission", title: "Make room for a bigger view.", caption: "Explore the trail, then decide if the climb is for you.", image: "ridge"),
        TrailPost(id: "rancho-1", trailID: "rancho", title: "Your next quiet moment.", caption: "Forest inspiration for a slower kind of afternoon.", image: "woods", video: "forest-walk"),
        TrailPost(id: "peaks-1", trailID: "peaks", title: "Take the scenic way.", caption: "A new perspective starts with a little preparation.", image: "summit"),
        TrailPost(id: "alum-2", trailID: "alum", title: "What would you notice along the way?", caption: "A second look at the kind of outing you could plan.", image: "woods", video: "forest-walk"),
        TrailPost(id: "mission-2", trailID: "mission", title: "Worth learning more about?", caption: "Check distance, elevation, and the plan before you go.", image: "summit"),
        TrailPost(id: "rancho-2", trailID: "rancho", title: "Bring your curiosity.", caption: "Learn a little more before adding a trail to your plans.", image: "forest"),
        TrailPost(id: "peaks-2", trailID: "peaks", title: "An adventure for another weekend.", caption: "Interested doesn't have to mean ready to go today.", image: "ridge"),
        TrailPost(id: "alum-3", trailID: "alum", title: "A gentle way to begin.", caption: "Find the time and the company that work for you.", image: "forest"),
        TrailPost(id: "mission-3", trailID: "mission", title: "Plan the climb, enjoy the day.", caption: "Keep this idea for when you're ready.", image: "ridge"),
        TrailPost(id: "rancho-3", trailID: "rancho", title: "A break that goes somewhere.", caption: "Outdoor inspiration, one trail idea at a time.", image: "woods"),
        TrailPost(id: "peaks-3", trailID: "peaks", title: "Something new on the horizon.", caption: "Explore the details to see whether this outing fits.", image: "summit")
    ]

    static func trail(_ id: String) -> Trail? { trails.first { $0.id == id } }
    static let fixtureNotice = "Demo trail data from the class test fixtures; some details are illustrative. Photos and video are sample scenery, not verified footage of these trails."
    static let safetyNotice = "Stay aware of your surroundings. Move to a safe place before reporting a hazard. Never approach wildlife or enter unsafe terrain to submit a report. You can mark the location afterward."
}
