# WorkManager 2.7.1 uses Room 2.2.5 to instantiate this database by reflection.
-keepclassmembers class androidx.work.impl.WorkDatabase_Impl {
    public <init>();
}
